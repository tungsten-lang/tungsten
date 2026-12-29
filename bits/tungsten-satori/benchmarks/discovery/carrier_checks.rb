# frozen_string_literal: true

require_relative "dynkin_checks"
require_relative "exceptional_tables"
require_relative "fundamental_checks"

# Independently exhaust the defining characters up to the candidate
# dimension. Compute highest multiplicity by subtracting weight counts,
# without using the solver's support inequalities or raising tests.
def carrier_partitions(total, largest = total, parts = [], &block)
  return yield parts if total.zero?

  [total, largest].min.downto(1) do |part|
    carrier_partitions(total - part, part, parts + [part - 1], &block)
  end
end

def check_classical_minimum(k, bound)
  witnesses = []
  tested = 0
  %i[sl so sp].each do |family|
    2.step do |r|
      dim = { sl: r*r - 1, so: r*(r - 1)/2, sp: r*(r + 1)/2 }.fetch(family)
      break if dim > bound
      next if (family == :so && r < 5) || (family == :sp && r.odd?)

      carrier_partitions(r) do |strings|
        next if family != :sl && strings.tally.any? { |a, m| m.odd? && a.odd? == (family == :so) }

        weights = strings.flat_map { |a| (-a).step(a, 2).to_a }
        character = Hash.new(0)
        weights.each_with_index do |u, i|
          weights.each_with_index do |v, j|
            next if (family == :so && j <= i) || (family == :sp && j < i)

            character[family == :sl ? u - v : u + v] += 1
          end
        end
        tested += 1
        next if character[k] == character[k + 2]

        abort "unexpected #{family}(#{r}) on #{strings}" if dim < bound || character[k] < character[k + 2]
        witnesses << [family, r]
      end
    end
  end
  expected = { 5 => [[:so, 9], [:sp, 8]], 8 => [[:sl, 5]], 12 => [[:sl, 7]],
               14 => [[:so, 9], [:sp, 8]], 16 => [], 22 => [] }.fetch(k)
  abort "incorrect sharp families" unless witnesses.uniq == expected
  puts "Checked #{tested} classical characters through dimension #{bound} for weight #{k}"
end

# Independently work backwards from weighted Dynkin labels. Evaluate
# positive roots on h, then recover the weights of the defining module.
def carrier_spectra(type, labels)
  a, b = labels
  if type == "G2"
    return [[a, b, a+b, 2*a+b, 3*a+b, 3*a+2*b], [0, a, -a, a+b, -a-b, 2*a+b, -2*a-b]]
  end

  if type == "E6"
    _, count, _, matrix = ROOT_TYPES.fetch(type)
    roots = tensor_coroots(matrix, count)
    torus = Matrix.rows(matrix).inverse * Vector.elements(labels)
    return [roots.map { |v| Vector.elements(v).inner_product(Vector.elements(labels)) },
            short_orbit(matrix, 0).map { |v| Vector.elements(v).inner_product(torus) }]
  end

  if type == "F4"
    # e2-e3, e3-e4, e4, (e1-e2-e3-e4)/2. The short roots and
    # two zero weights give the character of the 26-dimensional module.
    x = [a+b+labels[2], b+labels[2], labels[2]]
    x.unshift(2*labels[3] + x.sum)
    half = [-1, 1].repeated_permutation(3).map do |i, j, k|
      Rational(x[0]+i*x[1]+j*x[2]+k*x[3], 2)
    end
    short = x + half
    long = x.combination(2).flat_map { |u, v| [u+v, u-v] }
    return [short + long, [0, 0] + short.flat_map { |w| [w, -w] }]
  end

  # The initial simple roots are successive differences. In D the
  # final two are a difference and a sum, in C the last is twice e_l.
  family = type[0]
  last = case family
         when "A" then 0
         when "B" then labels.last
         when "C" then Rational(labels.last, 2)
         when "D" then Rational(labels.last - labels[-2], 2)
         end
  coords = [last]
  labels.take(labels.size - (family == "A" ? 0 : 1)).reverse_each { |w| coords.unshift(w + coords.first) }
  roots = coords.combination(2).map { |x, y| x - y }
  if family == "A"
    mean = Rational(coords.sum, coords.size)
    return [roots, coords.map { |x| x - mean }]
  end

  roots.concat(coords.combination(2).map { |x, y| x + y })
  roots.concat(coords) if family == "B"
  roots.concat(coords.map { |x| 2*x }) if family == "C"
  natural = coords.flat_map { |x| [x, -x] }
  natural << 0 if family == "B"
  [roots, natural]
end

# Character of an sl₂ module, optionally preserving a form. A missing
# intermediate weight, or a fractional weight, invalidates a diagram.
def carrier_strings(weights, form)
  return unless weights.all? { |w| w.denominator == 1 }

  freq = weights.map(&:to_i).tally
  return unless freq.all? { |w, count| freq[-w] == count }

  mult = (0..freq.keys.max).map { |w| freq.fetch(w, 0) - freq.fetch(w+2, 0) }
  return if mult.any?(&:negative?)
  return if form && mult.each_with_index.any? { |count, w| count.odd? && w.odd? == (form == :symmetric) }

  mult
end

# Include every possible complex simple quotient below the upper
# endpoint. Only q ≤ n is needed, without absolute simplicity or q | n.
def check_quotient_range(k, floor, bound)
  factors = { "A1" => 3, "A2" => 8, "B2" => 10, "G2" => 14, "A3" => 15,
              "B3" => 21, "C3" => 21, "A4" => 24, "D4" => 28, "A5" => 35,
              "B4" => 36, "C4" => 36, "D5" => 45, "A6" => 48,
              "F4" => 52, "B5" => 55, "C5" => 55, "A7" => 63, "D6" => 66 }
  pairs = 0
  real_pairs = 0
  diagrams = 0
  candidates = Hash.new(0)
  factors.each do |type, q|
    next if q >= bound

    pairs += (floor...bound).count { |n| q <= n }
    real_pairs += (floor...bound).count { |n| q == n || 2*q == n }
    rank = type[1].to_i
    form = { "A" => nil, "C" => :alternating }.fetch(type[0], :symmetric)
    [0, 1, 2].repeated_permutation(rank) do |labels|
      roots, natural = carrier_spectra(type, labels)
      adjoint = Array.new(rank, 0) + roots.flat_map { |w| [w, -w] }
      abort "incorrect #{type} roots" unless adjoint.size == q && roots.all? { |w| w >= 0 && w.denominator == 1 }
      diagrams += 1
      mult = carrier_strings(adjoint, :symmetric)
      next unless mult && mult.fetch(2, 0).positive? && mult.fetch(k, 0).positive?

      candidates[type] += 1
      abort "surviving #{type} diagram #{labels}" if carrier_strings(natural, form)
    end
  end
  expected = { 5 => [141, 516, { "A4" => 3, "D4" => 3, "A5" => 4 }], 8 => [51, 111, { "B3" => 1 }],
               12 => [298, 921, { "B4" => 1 }], 14 => [141, 516, {}],
               16 => [797, 5133, { "B5" => 1, "D6" => 1 }], 22 => [292, 1650, {}] }.fetch(k)
  abort "unexpected quotient census #{[pairs, diagrams, candidates]}" unless [pairs, diagrams, candidates] == expected

  # Positive controls at the sharp endpoint. The defining modules
  # for weights 12 and 14 are the single strings V6, V8 and V7.
  sharp = { 5 => [["B4", [2, 1, 0, 1], :symmetric], ["C4", [2, 2, 1, 0], :alternating]],
            8 => [["A4", [2, 2, 2, 2], nil]],
            12 => [["A6", [2]*6, nil]],
            14 => [["B4", [2]*4, :symmetric], ["C4", [2]*4, :alternating]],
            16 => [["E6", [2]*6, nil]], 22 => [["F4", [2]*4, :symmetric]] }
  sharp.fetch(k).each do |type, labels, form|
    roots, natural = carrier_spectra(type, labels)
    adjoint = Array.new(labels.size, 0) + roots.flat_map { |w| [w, -w] }
    mult = carrier_strings(adjoint, :symmetric)
    abort "lost #{type} endpoint" unless adjoint.size == bound && carrier_strings(natural, form) &&
      mult && mult.fetch(2, 0).positive? && mult.fetch(k, 0).positive?
  end
  abort "unexpected real quotient count #{real_pairs}" unless real_pairs == { 5 => 8, 8 => 5, 12 => 14, 14 => 8, 16 => 24, 22 => 11 }.fetch(k)
  puts "Excluded #{pairs} source dimension and quotient pairs (#{real_pairs} over ℝ) for weight #{k} in #{floor}..#{bound-1}, " \
       "#{diagrams} diagrams, #{candidates.values.sum} rejected by defining weights"
end

# Read the inclusion and the entire adjoint operator of the normalized
# coroot. Compare all weight multiplicities, including unmarked strings.
def check_carrier_weights(proof, h, ops, width, strings)
  text = proof[/^-> #{h}\.include .*? :=\n((?:    .*\n)+)/, 1]
  cols = Array.new(width + 3) { {} }
  text.scan(/if i = (\d+) then (.*?) else/) do |i, row|
    row.scan(/(?:\((-?\d+(?:\/\d+)?)\)\*)?\(([px]) (\d+)\)/) do |q, arg, j|
      cols.fetch(j.to_i - 1 + (arg == "p" ? 0 : 3))[i.to_i] = Rational(q || 1)
    end
  end
  abort "dependent marked vectors" unless simple_rank(cols.map(&:dup)) == width + 3
  ad = Matrix.zero(ops.size)
  cols[2].each do |j, q|
    ops.fetch(j).each { |i, k, c| ad[i - 1, k - 1] += (width - 1)*q*c }
  end
  weights = strings.flat_map { |k| (-k).step(k, 2).to_a }
  abort "incorrect adjoint character" unless ad.diagonal? && ad.each(:diagonal).sort == weights.sort
end

# Generate labelled trees without assuming a path or a fork. On a
# tree either orientation of each edge has the same principal minors.
# The Cartan matrix is diagonally similar to a real symmetric matrix,
# so Sylvester's criterion decides positivity using integer arithmetic.
def check_small_cartan
  counts = Hash.new(0)
  tested = 0
  (1..5).each do |rank|
    vertices = (0...rank).to_a
    vertices.combination(2).to_a.combination(rank-1) do |edges|
      seen = [0]
      seen.each do |v|
        edges.each { |pair| seen.concat(pair - seen) if pair.include?(v) }
      end
      next if seen.size < rank

      degree = edges.flatten.tally
      [1, 2, 3].repeated_permutation(edges.size) do |weights|
        tested += 1
        cartan = Matrix.scalar(rank, 2)
        edges.each_with_index do |(i, j), k|
          cartan[i, j] = -weights[k]
          cartan[j, i] = -1
        end
        next unless (1..rank).all? { |i| cartan.minor(0, i, 0, i).determinant.positive? }

        multiple = weights.each_index.select { |i| weights[i] > 1 }
        if multiple.empty?
          family = degree.value?(3) ? "D" : "A"
          abort "unrecognized branch" if degree.values.any? { |v| v > 3 } || degree.values.count(3) > 1
        else
          abort "multiple junctions" unless multiple.one? && degree.values.max <= 2
          i = multiple.first
          terminal = edges[i].any? { |v| degree[v] == 1 }
          family = weights[i] == 3 ? "G" : (terminal ? "BC" : "F")
        end
        counts["#{family}#{rank}"] += 1
      end
    end
  end
  expected = { "A1" => 1, "A2" => 1, "BC2" => 1, "G2" => 1, "A3" => 3, "BC3" => 6,
               "A4" => 12, "BC4" => 24, "D4" => 4, "F4" => 12, "A5" => 60, "BC5" => 120, "D5" => 60 }
  abort "wrong Cartan census #{tested} #{counts}" unless tested == 10_588 && counts == expected
  puts "Checked #{tested} weighted trees through rank five, #{counts.values.sum} positive Cartan matrices"
end

# Replay the false claims together. Each uses a fresh name and the
# original proof, so no damaged theorem can invalidate a later import.
def quotient_mutations(src, groups)
  copies = {}
  groups.each do |prefix, edits|
    edits.each do |label, (from, to)|
      name = "#{prefix}.#{label}"
      block = src[/^\+ #{Regexp.escape(name)} .*?(?=^\+ |^-> |^prop_structure |\z)/m]
      abort "missing mutation #{name}" unless block&.include?(from)
      copies["broken.#{name}"] = block.sub("+ #{name} ", "+ broken.#{name} ").sub(from, to)
    end
  end
  copies
end

def check_quotient_mutations(satori, path, src, copies)
  File.write(path, [src, *copies.values].join("\n"))
  out, ok, = run(satori, "--audit", "--no-cache", path)
  failed = out.scan(/^✗ .*?\(theorem ([\w.]+)\)/).flatten
  return if !ok && failed == copies.keys && out.scan(/^✗ /).size == copies.size

  abort "unexpected mutation results for #{copies.keys - failed}: #{out.lines.grep(/^✗ /).join}"
end

def check_simplicity(satori, path, only: nil, combined: false)
  tests = {
    "carrier" => ["carrier", {
      "detect" => ["(top : E v = o)", "(top : E v = v)"],
      "quintic" => ["36 ≤ n", "37 ≤ n"],
      "octic" => ["24 ≤ n", "25 ≤ n"],
      "exterior" => ["z u v + z v u", "z u v - z v u"],
      "symmetric" => ["z u v = z v u", "z u v = -z v u"],
      "four" => ["t*2+1 ≤ r", "t*2+2 ≤ r"],
      "dodecic" => ["48 ≤ n", "49 ≤ n"],
      "tetradecic" => ["36 ≤ n", "37 ≤ n"],
      "high" => ["18 ≤ k", "14 ≤ k"]
    }],
    "multiplicity" => ["string", {
      "two.rat" => ["(diff : a ≠ b)", "(diff : a = b)"],
      "double.rat" => ["(iso : K x (function.iterate F a x) = 0)", "(iso : K x (function.iterate F a x) = 1)"],
      "unique.real" => ["n < a+a+2", "n ≤ a+a+2"]
    }],
    "realization" => ["carrier", {
      "faithful" => ["(nv : v ≠ z)", "(nv : v = z)"],
      "derive" => ["(ef : br e f = h)", "(ef : br e f = z)"],
      "from_simple.real" => ["(model : carrier.Model.real mix z br n", "(model : carrier.Model.real mix z br (n+1)"]
    }],
    "linear" => ["linear", {
      "rank" => ["d = r+r", "d = r+r+2"],
      "image" => ["(live : ∃ u, T u ≠ o)", "(live : ∃ u, T u = o)"],
      "minimum" => ["bottom = 7", "bottom = 8"],
      "obstruction" => ["t = 10", "t = 5"]
    }],
    "form" => ["pairing", {
      "project" => ["(dis : ∀ x, P x → Q x → x = o)", "(dis : ∀ x, P x → Q x → x = x)"],
      "gram" => ["if i+j = k then", "if i+j = k+1 then"],
      "realize" => ["(cost : pairing.affordable n r", "(cost : pairing.affordable (n+1) r"]
    }],
    "complex" => ["paired", {
      "extend" => ["(hit : K y (function.iterate F a x) ≠ 0)", "(hit : K y (function.iterate F a x) = 0)"],
      "separate" => ["(im : K (J y)", "(im : K y"],
      "pair" => ["carrier.pair r a b p", "carrier.pair r a b (p+1)"],
      "unique" => ["r < a+a+2", "r ≤ a+a+2"],
      "flip" => ["R u (J x) = J (R u x)", "R u (J x) = R u x"],
      "derive" => ["K (J x) y = K x (J y)", "K (J x) y = -K x (J y)"]
    }],
    "factor" => ["factor", {
      "degree12" => ["factor.rule 12 48", "factor.rule 12 49"],
      "degree14" => ["factor.rule 14 36", "factor.rule 14 37"],
      "rank" => ["(d+d)", "d"],
      "live" => ["S (I u) x = J (S u x)", "S (I u) x = S (I u) x"],
      "pull.rat" => ["proj (br u v) = b (proj u) (proj v)", "proj (br u v) = b (proj v) (proj u)"],
      "minimum" => ["bound = 36", "bound = 37"],
      "bound.real" => ["bound = 24", "bound = 25"]
    }],
    "quotient" => ["cx", {
      "reduce" => ["y n ≠ complex.zero", "y n = complex.zero"],
      "equal" => ["cx.codim P n ≤ cx.codim Q n", "cx.codim Q n ≤ cx.codim P n"],
      "choose" => ["v ≠ cx.zero", "v = cx.zero"],
      "basis" => ["p (e i) i ≠ complex.zero", "p (e i) i = complex.zero"],
      "unique" => ["(Z : cx.reduced n P x z)", "(Z : cx.reduced n P z z)"],
      "congr" => ["(right : P (cx.diff y v))", "(right : P (cx.diff y y))"],
      "centerless" => ["P (B u v)", "P (B u cx.zero)"]
    }],
    "scalar" => ["cx", {
      "build.real" => ["p (br u v) = B (p u) (p v)", "p (br u v) = B (p v) (p u)"],
      "build.rat" => ["(a : ℝ)", "(b : ℝ)"],
      "quotient.real" => ["br u v ≠ o", "br u v = o"],
      "quotient.rat" => ["mix o br n B P p", "mix o br (n+1) B P p"]
    }],
    "complex_complement" => ["cx", {
      "disjoint" => ["x = cx.zero", "x = x"],
      "total" => ["P (cx.diff x y)", "P (cx.diff y y)"]
    }],
    "descent" => ["descent", {
      "cancel" => ["(Y : P (descent.bar x))", "(Y : P x)"],
      "project" => ["x ≠ cx.zero", "x = cx.zero"],
      "dimension" => ["cx.codim P n + cx.codim P n = n", "cx.codim P n + cx.codim P n = n+1"],
      "cross" => ["(Y : descent.other P y)", "(Y : P y)"]
    }],
    "complex_frame" => ["cx", {
      "pick" => ["(live : ¬ P v)", "(live : P v)"],
      "extend" => ["(fv : f v = complex.one)", "(fv : f v = complex.zero)"],
      "select" => ["m ≤ d", "m < d"]
    }],
    "complex_killing" => ["kill", {
      "cycle" => ["q j (Y (X (b j)))", "q j (X (X (b j)))"],
      "invariant" => ["B a y", "B y a"],
      "radical" => ["p h h ≠ complex.zero", "p h h = complex.zero"]
    }],
    "complex_inner" => ["kill", {
      "represent" => ["K x z = f x", "K x z = complex.one"],
      "commutator" => ["(B x y) =", "(B y x) ="],
      "inner" => ["(D x) (B z x)", "(D x) (B x z)"]
    }],
    "killing" => ["kill", {
      "live" => ["(hit : ¬ P (B h v))", "(hit : P (B h v))"],
      "weights.rat" => ["(ef : br e f = h)", "(ef : br e f = o)"],
      "weights.real" => ["(ef : br e f = h)", "(ef : br e f = o)"]
    }],
    "complex_roots" => ["roots", {
      "shift" => ["complex.add (u t) (v t)", "complex.sub (u t) (v t)"],
      "opposite" => ["v t = complex.neg (u t)", "v t = u t"],
      "partner" => ["(live : ¬ P x)", "(live : P x)"],
      "normalizer" => ["T (B y x)", "T (B y y)"],
      "direct" => ["u t ≠ v t", "u t = v t"],
      "coroot" => ["w t ≠ complex.zero", "w t = complex.zero"]
    }],
    "complex_cartan" => ["torus", {
      "choose" => ["∧ T h", "∧ ¬ T h"],
      "include" => ["t = x", "t = cx.zero"],
      "perp" => ["K x t = complex.zero", "K x t = K x t"],
      "cartan" => ["torus.shadow n B P K T", "torus.shadow n B P K P"],
      "resolve" => ["torus.spectral n B P T", "torus.spectral n B P P"],
      "construct" => ["K h h ≠ complex.zero", "K h h = complex.zero"]
    }],
    "complex_jordan" => ["jordan", {
      "bracket" => ["(complex.add a b)) d", "(complex.sub a b)) d"],
      "derivation" => ["(B s) D)", "(B cx.zero) D)"],
      "trace" => ["(flag : jordan.flag (B s) a x f)", "(flag : jordan.flag (B s) a s f)"],
      "spectral" => ["jordan.split n B P T", "jordan.split n B P P"]
    }],
    "triangular_orbit" => ["tri", {
      "relation" => ["k ≤ n ∧", "k < n ∧"],
      "peel" => ["(miss : ¬ U x)", "(miss : U x)"],
      "find" => ["¬ U v ∧ jordan.weight", "U v ∧ jordan.weight"]
    }],
    "triangular_frame" => ["tri", {
      "other" => ["(diff : b ≠ a)", "(diff : b = a)"],
      "lift" => ["tri.Part n B P s Q E", "tri.Part n B P v Q E"],
      "build" => ["jordan.flag (B s) a (e i) (p i)", "jordan.flag (B s) a (e i) (p (i+1))"],
      "split" => ["jordan.split n B P T", "jordan.split n B P P"]
    }],
    "complex_strings" => ["rs", {
      "top" => ["D j → j ≤ k", "D j → j < k"],
      "ladder" => ["(top : P (B x z))", "(top : P (B y z))"],
      "nonisotropic" => ["w (B x y) ≠ complex.zero", "w (B x y) = complex.zero"],
      "length" => ["j = k+l", "j = k+l+1"],
      "string" => ["rs.reflected v w k l", "rs.reflected v w l k"]
    }],
    "complex_reduced" => ["rs", {
      "middle" => ["j ≤ 1", "j < 1"],
      "no_double" => ["v t = rs.twice (w t)", "v t = w t"],
      "line" => ["cx.diff z (cx.mul a x)", "cx.diff x (cx.mul a z)"],
      "reduced" => ["c = complex.neg complex.one", "c = complex.zero"],
      "system" => ["rs.System n B P K T", "rs.System n B P K P"]
    }],
    "complex_euclidean" => ["rs", {
      "positive" => ["(nz : ¬ P t)", "(nz : P t)"],
      "normal" => ["w h = rs.num 2 ∧", "w h = rs.num 1 ∧"]
    }],
    "complex_triangular" => ["tri", {
      "algebraic" => ["(k+1) (by omega) c lead", "(k+2) (by omega) c lead"]
    }],
    "simple_roots" => ["base", {
      "avoid" => ["g i ≠ 0 →", "g i = 0 →"],
      "direction" => ["base.height r w ≠ 0", "base.height r w = 0"],
      "generate" => ["base.simple n B P T r w → Q w", "base.simple n B P T r w → ¬ Q w"]
    }],
    "root_axes" => ["base", {
      "axis" => ["base.Axis n B P K T w h", "base.Axis n B P K P w h"],
      "distinct" => ["¬ base.same T w v", "base.same T w v"],
      "entry" => ["complex.sub complex.zero (rs.num k)", "complex.add complex.zero (rs.num k)"],
      "obtuse" => ["complex.re (v h) ≤ 0", "complex.re (v h) < 0"]
    }],
    "simple_basis" => ["base", {
      "bond" => ["complex.re (w y) < 4", "complex.re (w y) < 3"],
      "eliminate" => ["complex.re (v x) = 0", "complex.re (v x) = 1"],
      "dual" => ["base.Dual n B P T r w h", "base.Dual n B P T r w r"],
      "fundamental" => ["f h = complex.one", "f h = complex.zero"]
    }],
    "root_partition" => ["base", {
      "mixed" => ["¬ (base.side T U", "(base.side T U"],
      "shorter" => ["base.height r b < base.height r w", "base.height r w < base.height r b"],
      "pure" => ["U w ∨ V w", "U w ∨ U w"]
    }],
    "connected_dynkin" => ["base", {
      "commute" => ["P (B x y)", "P x"],
      "ideal" => ["base.central n B P T U", "base.central n B P T (fun w => True)"],
      "small" => ["sl2.num.real l < 4", "sl2.num.real l ≤ 4"],
      "edges" => ["base.allowed k l", "base.allowed k (l+1)"],
      "connected_of_simple" => ["base.connected n B P K T r", "base.connected n B P K P r"],
      "derive" => ["base.Basis n B P K T r", "base.Basis n B P K P r"]
    }],
    "quotient_rank" => ["size", {
      "hyper" => ["cx.codim V n + 1", "cx.codim V n"],
      "rank" => ["cx.codim V n + m", "cx.codim V n + m + 1"],
      "cartan" => ["cx.codim T n + m", "cx.codim T n + m + 1"]
    }],
    "quotient_dimension" => ["size", {
      "recover" => ["f i x = complex.zero", "f i x = complex.one"],
      "roots" => ["cx.codim T n = m", "cx.codim T n = m+1"],
      "formula" => ["cx.codim P n = m+l", "cx.codim P n = m+l+l"]
    }],
    "cartan_heights" => ["tree", {
      "chamber" => ["0 ≤ complex.re (w x)", "complex.re (w x) ≤ 0"],
      "deduct" => ["< 2*complex.re", "< 1*complex.re"],
      "realize" => ["0-complex.re", "0+complex.re"]
    }],
    "dynkin_topology" => ["tree", {
      "degree" => ["(g : v ≠ u)", "(g : v = u)"],
      "acyclic" => ["p (n+1) = p 1", "p (n+1) = p (n+1)"],
      "unique" => ["(J : tree.peak m a h j)", "(J : j < m)"],
      "only" => ["(w : 2 ≤ a i j)", "(w : 1 ≤ a i j)"],
      "plain" => ["(w : 2 ≤ a i j)", "(w : 1 ≤ a i j)"]
    }],
    "dynkin_order" => ["tree", {
      "extend" => ["(down : h v ≤ h u)", "(down : h u ≤ h v)"],
      "inject" => ["i = b ∧", "i = b+1 ∧"],
      "cover" => ["tree.position m a c n p v", "tree.position m a c n p m"],
      "order" => ["(pos : 0 < m)", "(pos : 0 ≤ m)"]
    }],
    "dynkin_family" => ["family", {
      "cost" => ["5*h c < 6*h j", "5*h c < 5*h j"],
      "fork" => ["n k ≤ 4", "n k ≤ 3"],
      "bond" => ["a c j = 2", "a c j = 3"],
      "recognize" => ["family.chain m a c n ∨", "family.chain m a c n ∧"]
    }],
    "dynkin_rank" => ["family", {
      "append" => ["(fresh : ¬ U j)", "(fresh : U j)"],
      "finish" => ["m = d", "m = d+1"],
      "two" => ["m = 1+n j+n k", "m = n j+n k"],
      "three" => ["m = 1+n i+n j+n k", "m = 1+n i+n i+n k"]
    }],
    "quotient_labels" => ["weight", {
      "separate" => ["cx.codim T n + l", "cx.codim T n + l+1"],
      "units" => ["if j = i then complex.one", "if j = i then complex.zero"],
      "realize" => ["weight.Realization n B P T l e a", "weight.Realization n B P P l e a"]
    }],
    "signed_roots" => ["signed", {
      "flip" => ["w j - signed.label", "w j + signed.label"],
      "closed" => ["signed.root n t (signed.turn", "signed.root 0 t (signed.turn"],
      "generate" => ["(W : signed.root n t w)", "(W : signed.root (n+1) t w)"]
    }],
    "signed_count" => ["signed", {
      "unique" => ["b = i ∧ c = j", "b = j ∧ c = i"],
      "list" => ["(2*signed.half n t) f", "(signed.half n t) f"],
      "count" => ["2*n*(n+1)", "2*(n+1)*(n+1)"]
    }],
    "signed_inventory" => ["signed", {
      "separate" => ["∀ k ≤ n, signed.label", "∀ k < n, signed.label"],
      "orbit" => ["invt.orbit T (n+1)", "invt.orbit T n"],
      "analyze" => ["cx.codim T n = 2*", "cx.codim T n = 3*"]
    }],
    "minuscule_action" => ["strings", {
      "local" => ["strings.cartan l f v h x b", "strings.cartan l f v y x b"],
      "edge" => ["(e i t)", "(e i x)"],
      "build" => ["strings.Action n B P T", "strings.Action n B T T"]
    }],
    "quotient_generators" => ["walk", {
      "recover" => ["(live : ¬ P u)", "(live : P u)"],
      "step" => ["complex.add (u t) (v t)", "complex.sub (u t) (v t)"],
      "spaces" => ["U (y i) ∧ U (w i)", "U (y i) ∧ U (y i)"],
      "generate" => ["lift.Determined P T l x", "lift.Determined P T 0 x"]
    }],
    "commutator_paths" => ["walk", {
      "jacobi" => ["(J : walk.row n B U b)", "(J : walk.row n B U a)"],
      "mix" => ["(H : walk.row n B U a)", "(H : walk.row n B U b)"],
      "kill" => ["(h : P a)", "(h : ¬ P a)"],
      "propagate" => ["walk.check B G m E U V", "walk.check B G 0 E U V"],
      "equal" => ["P (cx.diff a b)", "P (cx.diff b b)"],
      "unique" => ["walk.independent B P G", "walk.independent B (cx.block n) G"],
      "replay" => ["(E i) (M i) (W i)", "(E i) (M i) (W (i+1))"],
      "force" => ["(same : walk.independent B P G)", "(same : walk.independent B P (fun a X Y => P a))"],
      "criterion" => ["walk.check B G m E", "walk.check B G 0 E"]
    }],
    "operator_coroots" => ["walk", {
      "trimmed" => ["walk.trim d v", "walk.trim 0 v"],
      "coroot" => ["d ≤ b → ∀ j", "d < b → ∀ j"]
    }],
    "minuscule_paths" => ["walk", {
      "cover" => ["walk.source l y w v p r", "walk.source 0 y w v p r"],
      "generated" => ["lift.Generated l f v p r A D", "lift.Generated l f v p r D A"],
      "operators" => ["r ≠ 0 → A = D", "r = 0 → A = D"],
      "plan" => ["walk.axis l x f v p", "walk.axis l x f (polar.other r v) p"],
      "construct" => ["m E z M W", "m E z M M"],
      "change" => ["U a = X a ∧ V a = Y a", "U a = Y a ∧ V a = X a"],
      "transport" => ["walk.Transport n B P T l e x y w", "walk.Transport n B P T l e x w y"]
    }],
    "quotient_action" => ["lift", {
      "interpolate" => ["cx.Dual P (p i)", "cx.Dual P (p (i+1))"],
      "bracket" => ["lift.law B U (E i) (E j)", "lift.law B U (E i) (E i)"],
      "invariant" => ["lift.skew_pair d q c A D", "lift.skew_pair d q c A A"],
      "preserve" => ["(V (E i))", "(V (E (i+1)))"],
      "determine" => ["lift.Determined P T l x", "lift.Determined P T 0 x"],
      "finite" => ["p b i < d", "p b i ≤ d"],
      "extend" => ["d q c (lift.act m z M) (lift.act m z W)", "d q c (lift.act m z W) (lift.act m z M)"]
    }],
    "minuscule_form" => ["polar", {
      "perfect" => ["x b ∧", "x (b+1) ∧"],
      "symmetry" => ["(self : r ≠ 0)", "(self : r = 0)"],
      "torus" => ["(polar.other r v) t y", "(polar.other r v) t x"],
      "arrow" => ["(nz : s ≠ 0)", "(nz : s = 0)"]
    }],
    "cartan_inventory" => ["stock", {
      "reflect" => ["0-a i j", "0+a i j"],
      "table" => ["stock.check l a k v next", "stock.check l a (k+1) v next"]
    }],
    "quotient_weights" => ["stock", {
      "transfer" => ["z h = z b", "z h = complex.one"],
      "fundamental" => ["(stock.form l e (v b)) y", "(stock.form l e (v j)) y"]
    }],
    "root_inventory" => ["invt", {
      "twice" => ["u x = rs.num 2", "u x = rs.num 1"],
      "preserve" => ["(ne : ¬ base.same T w u)", "(ne : base.same T w u)"],
      "pivot" => ["0 < complex.re (w (x i))", "1 < complex.re (w (x i))"],
      "lower" => ["< base.height r w", "≤ 0"],
      "complete" => ["invt.orbit T l e x w", "invt.orbit T 0 e x w"],
      "count" => ["cx.codim T n = k", "cx.codim T n = k+1"]
    }],
    "fundamental_minuscule" => ["mini", {
      "cartan" => ["(0-s*a i j)", "(0+s*a i j)"],
      "diagonal" => ["= mini.h i f w", "= 0"],
      "cross" => ["(u : mini.short (w i))", "(u : mini.short (w j))"],
      "sandwich" => ["(edge : a i j = 1)", "(edge : a i j = 2)"],
      "highest" => ["mini.node j i *", "mini.node j j *"],
      "isolate" => ["r ≤ k →", "r ≤ k+1 →"],
      "irreducible" => ["(hk : k < d)", "(hk : k ≤ d)"],
      "build" => ["mini.Module m a j d v", "mini.Module m a j (d+1) v"],
      "checked" => ["mini.check m a j d v", "mini.check m a j (d+1) v"],
      "certify" => ["(j d : ℕ) (v : ℕ → (ℕ → ℝ)) (bond : mini.bonds m a)", "(j d : ℕ) (v : ℕ → (ℕ → ℝ)) (bond : j < m)"]
    }],
    "fundamental_path" => ["mini", {
      "forward" => ["mini.shift a i 1", "mini.shift a i (-1)"],
      "neighbor" => ["∃ k < m+1", "∃ k < m"],
      "rows" => ["mini.Table m a 0 (m+1)", "mini.Table m a 0 m"]
    }],
    "path_inventory" => ["chain", {
      "reflect" => ["(chain.swap i c)", "c"],
      "generate" => ["∀ b < c", "∀ b ≤ c"],
      "unique" => ["(ne : b ≠ c)", "(ne : b = c)"],
      "enumerate" => ["j < l*(l+1)", "j ≤ l*(l+1)"],
      "list" => ["(l*(l+1)) f", "(l*l) f"],
      "analyze" => ["cx.codim T n = l*(l+1)", "cx.codim T n = l*(l+2)"]
    }],
    "quotient_fundamental" => ["fund", {
      "three" => ["cx.codim P n = 3", "cx.codim P n = 4"],
      "span" => ["cx.codim P n ≤ 3", "cx.codim P n ≤ 4"],
      "matrix" => ["fund.action n B P a b c u v", "fund.action n B P a c b u v"],
      "invariant" => ["complex.add (fund.det", "complex.sub (fund.det"],
      "irreducible" => ["fund.simple x y a b c", "fund.simple x x a b c"],
      "rank_one" => ["fund.action n B P a b c u v", "fund.action n B P c b a u v"]
    }],
    "fundamental_adjoint" => ["adj", {
      "killed" => ["P (B x z)", "P x"],
      "label" => ["z h = rs.num l", "z h = rs.num (l+1)"],
      "fundamental" => ["z h = complex.one", "z h = complex.zero"],
      "irreducible" => ["(live : ¬ P x)", "(live : P x)"]
    }],
    "triangular_words" => ["triword", {
      "reduce" => ["I (B a b) (lift.commute X Y)", "I (B a b) (lift.commute Y X)"],
      "triangular" => ["G a X ∨ F a X", "G a X ∨ F a Y"]
    }],
    "chevalley_serre" => ["cs", {
      "length" => ["(B x) (m+1) z", "(B x) m z"],
      "derive" => ["cs.System n B P T r l e x y w", "cs.System n B P T r l e x w y"]
    }],
    "triangular_decomposition" => ["cs", {
      "bracket" => ["h (a+b)", "h (a-b)"],
      "split" => ["(fun t => t < 0)", "(fun t => 0 < t)"],
      "support" => ["g (0-base.height r w)", "g (base.height r w)"],
      "direct" => ["(dead : P (cx.add (cx.add a t) b))", "(dead : P (cx.add a t))"],
      "decompose" => ["cs.Triangular n B P T r", "cs.Triangular n B P T cx.zero"]
    }],
    "minuscule_arrows" => ["cs", {
      "high" => ["strings.op v p i 1", "strings.op v p i (-1)"],
      "lower" => ["cs.unit (p t i)", "cs.unit t"],
      "columns" => ["X (cs.unit 0) 0", "X (cs.unit 0) d"],
      "vanish" => ["(F : lift.Finite d X)", "(F : lift.Finite (d+1) X)"]
    }],
    "triangular_letters" => ["hw", {
      "triangular" => ["i ≠ k → lift.commute (E i)", "i = k → lift.commute (E i)"],
      "positive" => ["0 < base.height r u", "base.height r u < 0"],
      "negative" => ["base.height r u < 0", "0 < base.height r u"]
    }],
    "minuscule_triangular" => ["cs", {
      "positive" => ["0 < base.height r u", "base.height r u < 0"],
      "negative" => ["base.height r u < 0", "0 < base.height r u"],
      "head" => ["(dead : P b)", "(dead : cx.block n b)"]
    }],
    "faithful_action" => ["cs", {
      "faithful" => ["(active : U x ≠ walk.empty)", "(active : U x = walk.empty)"],
      "both" => ["cs.Faithful n P M", "cs.Faithful n P (fun a => walk.empty)"],
      "iterate" => ["(lift.commute (U x)) k (U y)", "(lift.commute (U y)) k (U x)"],
      "transfer" => ["(dead : P (function.iterate (B x) k y))", "(dead : P (function.iterate (B x) (k+1) y))"]
    }],
    "representation_descent" => ["cs", {
      "kills" => ["(dead : P b)", "(dead : T b)"],
      "padding" => ["cs.padded d X", "cs.padded 0 X"],
      "null" => ["(form : polar.Form d q c s)", "(form : polar.Form 0 q c s)"],
      "independent" => ["walk.independent B P", "walk.independent B T"],
      "descend" => ["cs.Descent n B P T r l e x y w", "cs.Descent n B P T r l e x w y"]
    }],
    "highest_words" => ["hw", {
      "head" => ["(dead : P b)", "(dead : T b)"],
      "rules" => ["complex.of_real (0-a i k)", "complex.of_real (a i k)"]
    }],
    "highest_descent" => ["hw", {
      "null" => ["(dead : P b)", "(dead : T b)"],
      "independent" => ["walk.independent B P", "walk.independent B T"]
    }],
    "highest_model" => ["hw", {
      "preserve" => ["(A : hw.polar l d s E F Q)", "(A : hw.polar l d s E E Q)"],
      "build" => ["(nz : ∃ j < l, v j ≠ 0)", "(nz : ∃ j < l, v j = 0)"]
    }],
    "highest_carrier" => ["hw", {
      "action" => ["hw.Chart d m o c J p f", "hw.Chart 0 m o c J p f"],
      "form" => ["hw.Chart d m o c J p f", "hw.Chart 0 m o c J p f"]
    }],
    "highest_matrix" => ["hw", {
      "recover" => ["(h : hw.recovery l d E R)", "(h : hw.recovery l d R E)"],
      "generate" => ["(parents : hw.parents l d F)", "(parents : hw.parents l 0 F)"],
      "fibre" => ["x b ≠ complex.zero", "x b = complex.zero"],
      "dimension" => ["cx.codim P d + hw.multiplicity l d v w = d", "cx.codim P d + hw.multiplicity l d v w = d+1"]
    }],
    "highest_simple" => ["hw", {
      "primitive" => ["x = cx.mul (x 0)", "x = cx.mul (x 1)"],
      "span" => ["∀ b < d, I (cs.unit b)", "∀ b < d, I (cs.unit 0)"],
      "simple" => ["I y ∧ y ≠ cx.zero", "I y ∧ y = cx.zero"],
      "spectrum" => ["hw.Spectrum l d a v", "hw.Spectrum l d a a"]
    }],
    "highest_pairing" => ["hw", {
      "adjoint" => ["hw.skew (hw.pair d Q)", "hw.skew (hw.pair d A)"]
    }],
    "highest_tables" => ["small", {
      "A6.local" => ["small.A6.v", "small.A6.a"],
      "B4.form" => ["hw.paired 4 9 1", "hw.paired 4 9 2"],
      "C4.form" => ["hw.paired 4 8 2", "hw.paired 4 8 1"],
      "D5.form" => ["hw.paired 5 10 1", "hw.paired 5 10 2"],
      "A1.local" => ["hw.check 1 2 small.A1.a", "hw.check 1 2 small.A1.v"]
    }],
    "highest_small" => ["hw", {
      "even" => ["(hi : l ≤ 5)", "(hi : l ≤ 6)"],
      "odd" => ["(hi : l ≤ 4)", "(hi : l ≤ 5)"],
      "symplectic" => ["(hi : l ≤ 4)", "(hi : l ≤ 5)"],
      "chain" => ["(hi : l ≤ 6)", "(hi : l ≤ 7)"],
      "triple" => ["hw.table 2 a 1 7", "hw.table 2 a 2 7"]
    }],
    "quotient_structure" => ["diagram", {
      "serre" => ["diagram.Serre l a h", "diagram.Serre l a (fun i k => h k i)"],
      "descend" => ["diagram.Descends l a d v p q c r j", "diagram.Descends l a d v p q c r (j+1)"],
      "analyze" => ["diagram.Structure n B P K T r l m", "diagram.Structure n B P K T r m l"],
      "derive" => ["base.Basis n B P K T r", "base.Basis n B P K P r"]
    }],
    "cartan" => ["dyn", {
      "slope" => ["h 0 + h (i+1) <", "h 0 + h (i+1) + 1 <"],
      "bridge" => ["h 1 < h 0", "h 0 < h 1"],
      "cycle" => ["(a : h n = h 0)", "(a : h n = h n)"]
    }],
    "dynkin_numbering" => ["number", {
      "cross" => ["if j = k then", "if j ≠ k then"],
      "center" => ["if i = 0 then a c j", "if i = 1 then a c j"],
      "spine" => ["number.line l u v i b", "number.line l v u i b"],
      "branch" => ["number.fork (n x) (n y)", "number.fork (n y) (n x)"],
      "order" => ["number.Copy m a A", "number.Copy (m+1) a A"]
    }],
    "dynkin_classical" => ["number", {
      "odd" => ["number.line n 2 1", "number.line n 1 2"],
      "symplectic" => ["number.line (n-1) 1 2", "number.line (n-1) 2 1"],
      "even" => ["number.fork (n-2) 1", "number.fork (n-1) 1"]
    }],
    "quotient_numbering" => ["number", {
      "relabel" => ["(fun i => e (f i))", "(fun i => e (f 0))"],
      "quotient" => ["number.Canonical l A", "number.Canonical (l+1) A"]
    }],
    "highest_coordinates" => ["chart", {
      "extend" => ["chart.exists (d+1)", "chart.exists (d+2)"],
      "dimension" => ["sl2.Dimension.real m o d", "sl2.Dimension.real m o (d+1)"],
      "carrier" => ["hw.carrier d o", "hw.carrier (d+1) o"],
      "choices" => ["(hi : d ≤ 10)", "(hi : d ≤ 11)"]
    }],
    "exceptional_inventory" => ["exceptional", {
      "G2.check" => ["number.line 1 3 1", "number.line 1 1 3"],
      "F4.check" => ["number.line 1 1 2", "number.line 1 2 1"],
      "E6.check" => ["72", "71"],
      "E7.check" => ["126", "125"],
      "E8.check" => ["240", "239"]
    }],
    "diagram" => ["dyn", {
      "layout" => ["(pos : 0 < l)", "(pos : 0 ≤ l)"],
      "linear" => ["l*(l+1)", "l*(l+2)"],
      "signed" => ["2*l*l", "2*l*l+1"],
      "even" => ["+ 2*l", "+ l"],
      "rank" => ["dyn.ranks l t a b c", "dyn.ranks (l+1) t a b c"],
      "measure" => ["dyn.layers 4 0 l", "dyn.layers 4 2 l"],
      "census" => ["dyn.Inventory l m t", "dyn.Inventory l (m+1) t"],
      "account" => ["q = m+l", "q = m+l+1"],
      "multiple" => ["t = 3 ∧ a = 1 ∧ b = 1", "t = 3 ∧ a = 1 ∧ b = 2"],
      "trivalent" => ["c ≤ 4", "c < 4"],
      "finite" => ["dyn.family t a b c", "dyn.family t a c b"],
      "realize" => ["(small : m+l < 52)", "(small : m+l < 56)"],
      "choose" => ["r ≤ 10", "r ≤ 9"],
      "classify" => ["q < 36", "q ≤ 36"],
      "dimensions" => ["q = 21", "q = 22"]
    }],
    "gap" => ["gap", {
      "strings.real" => ["k+4 ≤ n", "k+5 ≤ n"],
      "strings.rat" => ["(distinct : 2 < k)", "(distinct : 2 ≤ k)"],
      "bound.rat" => ["bound = 18", "bound = 19"],
      "bound.real" => ["bound = 15", "bound = 16"],
      "contradiction.real" => ["(active : br h x ≠ o)", "(active : br h x = o)"]
    }]
  }
  tests = only.to_h { |file| [file, tests.fetch(file)] } if only
  broken = {}
  tests.each do |file, (prefix, changes)|
    name = %w[base size tree diagram fund adj invt mini chain family stock weight signed strings polar lift walk cs triword hw small number chart exceptional].include?(prefix) || file.start_with?("complex_", "triangular_") ? file : "sl2_#{file}"
    prelude = File.expand_path("../../prelude/algebra/#{name}.sat", __dir__)
    src = File.read(prelude)
    abort "unexpected #{file} axiom" if src.match?(/^\s*(?:@\[[^\]]+\]\s*)?axiom\b/)
    groups = { prefix => changes }
    if file == "exceptional_inventory"
      abort "stale exceptional inventories" unless src == exceptional_tables
    elsif file == "diagram"
      catalog = src[/^\+ torus\.catalog .*?(?=^\+ )/m]
      abort "diagram census requires a size bound or model" unless catalog&.include?("number.quotient") &&
        catalog.include?("dyn.layout") && catalog.include?("dyn.census") && !catalog.match?(/small|hw\.|cx\.codim P n </)
      boundary = src[/^\+ torus\.recognition .*?(?=^\+ )/m]
      abort "recognition requires external data" unless boundary&.include?("torus.catalog") &&
        boundary.include?("dyn.realize") && !src.include?("-> torus.recognition ") &&
        !boundary.match?(/hw\.carrier|cx\.Action|dyn\.Models/)
      groups["torus"] = {
        "catalog" => ["cx.codim P n = m+l", "cx.codim P n = m+l+1"],
        "recognition" => ["(small : cx.codim P n < 52)", "(small : cx.codim P n < 56)"],
        "read" => ["2 ≤ d ∧ d ≤ 10", "2 ≤ d ∧ d ≤ 9"],
        "lower.rat" => ["bound ≤ cx.codim P n", "bound < cx.codim P n"],
        "lower.real" => ["bound ≤ cx.codim P n", "bound < cx.codim P n"]
      }
      groups["cx"] = {
        "faithful" => ["(hit : ¬ P v)", "(hit : P v)"],
        "bound.rat" => ["bound = 36", "bound = 37"]
      }
    end
    if combined
      broken.merge!(quotient_mutations(src, groups)) { |name| abort "duplicate mutation #{name}" }
      next
    end
    out, ok, = run(satori, "--audit", "--no-cache", prelude)
    names = src.scan(/^\+ ([\w.]+)/).flatten
    abort out unless ok && out.scan(/^✓ ([\w.]+) :/).flatten == names
    if %w[size tree diagram fund adj invt mini chain family stock weight signed strings polar lift walk cs triword hw small number chart exceptional].include?(prefix) || file == "diagram"
      check_quotient_mutations(satori, path, src, quotient_mutations(src, groups))
    else
      groups.each { |name, edits| check_ambient_failures(satori, path, src, name, edits) }
    end
    puts "Audited #{names.size} #{file} theorems and rejected #{groups.values.sum(&:size)} mutations"
  end
  return unless combined

  lines = ["import algebra.sl2_diagram", "import algebra.sl2_gap"]
  broken["broken.number.repeat"] = <<~SAT
    + broken.number.repeat : number.Copy 2 (number.line 1 3 1) (number.line 1 3 1)
      refine ⟨(fun i => 0),?_,?_,?_⟩ <;> decide
  SAT
  damaged_orbits(lines, broken)
  damaged_inventories(lines, broken)
  damaged_signed(lines, broken)
  damaged_highest(satori, lines, broken)
  check_quotient_mutations(satori, path, lines.join("\n"), broken)
  puts "Rejected #{broken.size} topology, dimension and representation mutations"
end

# Read complex matrices from the emitted actions. Close their *real*
# Lie span by exact row reduction on the two rational components.
def unitary_span(generators)
  queue = generators.dup
  pivots = {}
  until queue.empty?
    x = queue.shift
    v = x.to_a.flatten.flat_map { |z| [z.real, z.imag] }
    v.each_with_index do |a, i|
      next if a.zero?

      if (row = pivots[i])
        row.each { |j, q| v[j] -= a*q }
      else
        pivots[i] = v.each_index.filter_map { |j| [j, v[j].quo(a)] unless v[j].zero? }.to_h
        generators.each { |g| queue << g*x - x*g }
        break
      end
    end
  end
  pivots.size
end

def check_unitary(proof, labels, name, width)
  h = "#{name}Unitary"
  r = { 6 => 7, 9 => 5 }.fetch(width)
  law = proof[/^\+ #{name}Grade\.linearBound .*?(?=^  obtain )/m]
  abort "representation bound requires a form" unless law&.end_with?(" : #{r} ≤ r\n") &&
    law.include?("carrier.Linear.") && law.include?("linear.Imag") &&
    law.include?(".sourceAction") && law.include?(".sourceBracket") &&
    !law.match?(/carrier\.(?:Model|Matrix|cost)|string\.Form/)
  abort "wrong type A cost" unless proof.match?(/^\+ #{name}Grade\.linearCost .* : #{r*r-1} ≤ n$/)
  %w[symmetric alternating preserveRe preserveIm traceRe traceIm].each do |law|
    abort "missing #{law}" unless labels.include?("#{h}.#{law}")
  end
  %w[recover inverseRe inverseIm bracketRe bracketIm].each do |law|
    n = law == "recover" ? width+3 : r
    abort "missing #{law}" unless (1..n).all? { |i| labels.include?("#{h}.#{law}#{i}") }
  end
  rows = lambda do |part, &block|
    body = proof[/^-> #{h}\.#{part} .*? :=\n((?:    .*\n)+)/, 1]
    abort "missing #{part}" unless body
    body.scan(/if i = (\d+) then (.*?) else/) { |i, row| block.call(i.to_i-1, row) }
  end
  gram = Matrix.zero(r)
  ops = Array.new(width+3) { Matrix.zero(r) }
  [1, 1i].each_with_index do |factor, part|
    rows.call(%w[gr gi][part]) do |i, row|
      row.scan(/(?:\((-?\d+(?:\/\d+)?)\)\*)?\(u (\d+)\)/) do |q, j|
        gram[i, j.to_i-1] += factor*Rational(q || 1)
      end
    end
    rows.call(%w[re im][part]) do |i, row|
      terms = row.scan(/(?:\((-?\d+(?:\/\d+)?)\)\*)?\(([px]) (\d+)\)\)\*\(u (\d+)\)/)
      abort "unparsed matrix" unless terms.size == row.scan(/\(u /).size
      terms.each do |q, kind, l, j|
        ops.fetch(l.to_i-1 + (kind == "x" ? 3 : 0))[i, j.to_i-1] += factor*Rational(q || 1)
      end
    end
  end
  # An involutory Hermitian matrix with trace 1 has signature
  # ((r+1)/2, (r-1)/2). Check the full ambient dimension independently.
  abort "bad signature" unless gram == gram.adjoint && gram*gram == Matrix.identity(r) && gram.trace == 1
  abort "outside su" unless ops.all? { |x| x.trace.zero? && x.adjoint*gram + gram*x == Matrix.zero(r) }
  f, e, t, *xs = ops
  abort "bad triple" unless e*f - f*e == t && (t*e - e*t)*(width-1) == e*2 && (f*t - t*f)*(width-1) == f*2
  abort "bad highest line" unless e*xs.last == xs.last*e && t*xs.last - xs.last*t == xs.last
  abort "incomplete unitary algebra" unless unitary_span(ops) == r*r-1
end

# Recover the Cartan from the bracket alone. The root labels, coroot
# coordinates, regular element and inverse Gram matrix are all outputs
# to compare against independent computations in the original basis.
def check_cartan(proof, h, ops, rank, roots)
  diag = ops.select { |_, entries| entries.all? { |i, j, _| i == j } }.keys
  abort "wrong Cartan rank" unless diag.size == rank && diag.sort == (ops.keys - roots.keys).sort
  n = ops.size
  weights = Matrix.zero(n, rank)
  diag.each_with_index do |d, j|
    ops.fetch(d).each { |i, _, q| weights[i-1, j] += q }
  end
  # A root bracket has the sum weight, even if that sum is zero.
  ops.each do |i, entries|
    entries.each do |k, j, _|
      abort "wrong bracket weight" unless weights.row(i-1) + weights.row(j-1) == weights.row(k-1)
    end
  end
  rows = lambda do |label|
    body = proof[/^-> #{h}\.#{label} .*? :=\n((?:    .*\n)+)/, 1]
    abort "missing #{label}" unless body
    body.scan(/if i = (\d+) then (.*?) else/).to_h { |i, row| [Integer(i), row] }
  end
  torus = Matrix.zero(rank)
  rows.call("torus").each do |d, row|
    row.scan(/(?:\((-?\d+(?:\/\d+)?)\)\*)?\(a (\d+)\)/) do |q, j|
      torus[diag.index(d), j.to_i-1] += Rational(q || 1)
    end
  end
  abort "dependent coroots" unless torus.rank == rank
  labels = weights * torus
  ops.each_key do |i|
    abort "mislabeled root" unless labels.row(i-1).to_a == roots.fetch(i, Array.new(rank, 0))
    name = roots.key?(i) ? "regular" : "centralizer"
    abort "missing #{name}#{i}" unless proof.include?("+ #{h}.#{name}#{i} (")
  end
  column = lambda do |label|
    xs = rows.call(label).transform_values { |x| Rational(x.delete("()")) }
    (1..rank).map { |i| xs.fetch(i, 0) }
  end
  point = column.call("regular")
  spectrum = (labels * Vector.elements(point)).to_a
  abort "regular element failed to separate roots" unless spectrum.count(0) == rank &&
    spectrum.reject(&:zero?).uniq.size == roots.size

  # K_ij = tr(ad_i ad_j). Compute the full pairing, including every
  # opposite pair, before comparing the restriction to the root sum.
  matrices = ops.values.map { |entries| entries.to_h { |i, j, q| [[i, j], q] } }
  form = Matrix.build(n) { |i, j| matrices[i].sum { |(a, b), q| q * matrices[j].fetch([b, a], 0) } }
  abort "degenerate trace form" unless form.symmetric? && form.rank == n
  roots.each_key do |i|
    partners = ops.keys.reject { |j| form[i-1, j-1].zero? }
    abort "bad opposite root" unless partners.one? && labels.row(i-1) == -labels.row(partners.first-1)
  end
  gram = torus.transpose * Matrix.build(rank) { |i, j| form[diag[i]-1, diag[j]-1] } * torus
  dual = Matrix.columns((1..rank).map { |i| column.call("dualK#{i}") })
  abort "bad Cartan trace dual" unless gram == labels.transpose * labels && gram * dual == Matrix.identity(rank)
  abort "unchecked Killing form" unless proof.include?("+ #{h}.killingTrace ") &&
    (1..rank).all? { |i| proof.include?("+ #{h}.killingDual#{i} ") }
  check_root_strings(roots.values, dual)
  simple = proof.scan(/^-- #{h} simple p\d+ (.+)$/).map { |row| row.first.split.map(&:to_i) }
  heights = root_heights(simple, roots.values)
  abort "wrong height vector" unless proof.include?("-- #{h} heights #{heights.join(' ')}\n") &&
    rank.times.all? { |i| proof.include?("+ #{h}.cartanHeight#{i} : ") }
  law = proof[/^\+ #{h}\.cartanDecomposition .*?(?=^\+ )/m]
  abort "missing unconditional Cartan and root system" unless law&.include?("rs.System n B P K T") &&
    law.include?("tri.unconditional n B P Q.quotient K T R") &&
    law.include?("rs.system n B P Q.quotient K T R C central") &&
    law.include?("∃ r l m, diagram.Structure n B P K T r l m") &&
    law.include?("diagram.derive n B P Q.quotient K T R system central basis") &&
    law.include?("base.derive n B P Q.quotient K T R system central") &&
    !law.match?(/recognition|jordan\.split|tri\.closed|carrier\.|dyn\.|factor\./)
  f4 = proof.include?("+ #{h}.minimumModel ") && proof.include?("+ #{h}.inventory ")
  e6 = proof.include?("-- #{h} natural E6 27 ") && proof.include?("+ #{h}.inventory ")
  if f4 || e6 || proof.include?("+ #{h}.diagramBound ")
    check_inventory_proof(proof, h, simple, roots.values)
    defining = 26 if f4
    defining = 27 if e6
    check_fundamental_modules(proof, h, ops, simple, roots, diag, torus, dual, defining: defining)
  end
  [point, gram.determinant]
end

# The cheap bound and the sharp bound must quantify over identical input
# data. In particular the latter cannot ask for an ordered diagram or a model.
def check_root_bound(proof, h, n, field)
  original = proof[/^\+ #{h}\.abstractBound (.*?) : \d+ ≤ n$/m, 1]
  law = proof[/^\+ #{h}\.rootBound .*?(?=^\+ |^-> |^-- |\z)/m]
  abort "unexpected premises on #{h}.rootBound" unless original&.include?("sl2.Lie.#{field}") &&
    original.include?("sl2.Dimension.#{field}") && original.include?(".sourceAction") &&
    original.include?(".sourceBracket") && !original.match?(/β|carrier\.|recognition|dyn\.|hw\.|torus\.|cx\.|factor\./) &&
    law&.start_with?("+ #{h}.rootBound #{original} : #{n} ≤ n\n") &&
    law.include?("torus.read n B P Q.quotient K T R system central analysis") &&
    law.include?("torus.lower.#{field} mix o c br L n B P p Q data")
end

def check_simple_witness(labels, h, width, n)
  abort "missing simplicity" unless labels.include?("#{h}.simple")
  %w[recover restrict skew jacobi].each do |law|
    count = law == "recover" ? width + 3 : n
    abort "missing #{law}" unless (1..count).all? { |i| labels.include?("#{h}.#{law}#{i}") }
  end
end

# Combine fields in each invocation to exercise independent quotient
# constructions. The expected strings are read only by the verifier.
MINIMUM_CASES = [
  ["quintic", 6, 18, 36, "rat", "C4", [10, 6, 5, 5, 2, 0, 0, 0]],
  ["octic", 9, 15, 24, "real", "A4", [8, 6, 4, 2]],
  ["dodecic", 13, 16, 48, "rat", "A6", [12, 10, 8, 6, 4, 2]],
  ["tetradecic", 15, 18, 36, "real", "C4", [14, 10, 6, 2]],
  ["degree22", 23, 26, 52, "rat", "F4", [22, 14, 10, 2]]
].freeze

def verify_minima(proof, cases)
  abort "classification in direct mode" if proof.match?(/carrier\.Matrix|cx\.recognition|\.diagramBound/)
  labels = proof.scan(/^\+ ([\w.]+)/).flatten
  broken = {}
  cases.each do |name, width, floor, n, field, type, strings|
    h = "#{name}Grade"
    check_root_bound(proof, h, n, field)
    check_source_generators(proof, h, labels, width, n, floor: floor)
    ops = verify_simple_orbit(proof, h, n)
    check_simple_witness(labels, h, width, n)
    _, rank, roots = check_root_data(proof, h, type, n, "adjoint")
    check_cartan(proof, h, ops, rank, roots)
    check_carrier_weights(proof, h, ops, width, strings)
    edits = { "rootBound" => [" : #{n} ≤ n", " : #{n+1} ≤ n"] }
    if type == "F4"
      hypotheses = proof[/^\+ #{h}\.abstractBound (.*?) : \d+ ≤ n$/m, 1]
      model = proof[/^\+ #{h}\.minimumModel .*?(?=^\+ |^-> |^-- |\z)/m]
      abort "missing F4 extremal model" unless model&.start_with?("+ #{h}.minimumModel #{hypotheses} (size : n = 52) :") &&
        model.include?("cx.codim P n = 52 ∧ hw.result n B P 1 26") && model.include?("torus.f4 ")
      edits["minimumModel"] = ["hw.result n B P 1 26", "hw.result n B P 2 26"]
    end
    broken.merge!(quotient_mutations(proof, h => edits))
  end
  [labels, broken]
end

def run_minima(satori)
  Dir.mktmpdir("satori-minima") do |dir|
    path = File.join(dir, "minima.sat")
    MINIMUM_CASES.each_slice(2) do |cases|
      inputs = cases.map do |name, width, floor, n, field|
        check_classical_minimum(width - 1, n)
        check_quotient_range(width - 1, floor, n)
        src = File.read(File.join(__dir__, "tensor_#{name}.sat"))
        field == "real" ? src.tr("ℚ", "ℝ") : src
      end
      File.write(path, inputs.join("\n"))
      proof, ok, gen = run(satori, "discover-extension", "--prove-input", path)
      abort proof unless ok
      labels, broken = verify_minima(proof, cases)
      File.write(path, proof)
      out, ok, audit = run(satori, "--audit", "--no-cache", path)
      abort out unless ok && labels == labels.uniq && out.scan(/^✓ ([\w.]+) :/).flatten == labels
      check_quotient_mutations(satori, path, proof, broken)
      minima = cases.map { |name, _, _, n, field| "#{name} #{field} minimum #{n}" }
      puts "#{minima.join(', ')}, #{labels.size} proofs, #{(gen+audit).round(3)} s"
      puts "Rejected #{broken.size} altered claims"
    end
  end
end

# Check both fields in a single discovery session. Only the second
# problem may use real descent, and neither may reuse the other's torus.
def run_cartan(satori, scope: :all)
  Dir.mktmpdir("satori-cartan") do |dir|
    path = File.join(dir, "cartan.sat")
    files = %w[carrier multiplicity linear factor gap
               dynkin_numbering dynkin_classical quotient_numbering highest_coordinates exceptional_inventory
               quotient_rank quotient_dimension cartan_heights dynkin_topology dynkin_order dynkin_family dynkin_rank root_inventory
               cartan_inventory quotient_weights quotient_labels signed_roots signed_count signed_inventory
               minuscule_action minuscule_form quotient_action
               quotient_generators commutator_paths operator_coroots minuscule_paths
               triangular_words chevalley_serre triangular_decomposition minuscule_arrows triangular_letters minuscule_triangular faithful_action representation_descent
               highest_words highest_descent highest_model highest_carrier highest_matrix highest_simple highest_pairing highest_tables highest_small
               fundamental_minuscule fundamental_path path_inventory quotient_fundamental
               fundamental_adjoint quotient_structure diagram]
    files.concat(%w[simple_roots root_axes simple_basis root_partition connected_dynkin]) unless scope == :topology
    if scope == :all
      files.concat(%w[complex_frame complex_killing complex_inner killing complex_roots complex_cartan
                      complex_jordan triangular_orbit triangular_frame complex_strings complex_reduced
                      complex_euclidean complex_triangular cartan])
    end
    # The focused run loads the entire dependency chain once for the
    # positive examples and once for the independent damaged claims.
    check_dynkin_families(satori, path)
    check_simplicity(satori, path, only: files, combined: scope == :topology)
    return if scope == :topology

    quintic = File.read(File.join(__dir__, "tensor_quintic.sat"))
    octic = File.read(File.join(__dir__, "tensor_octic.sat")).tr("ℚ", "ℝ")
    File.write(path, [quintic, octic].join("\n"))
    proof, ok, gen = run(satori, "discover-extension", "--prove-input", "--classified", path)
    abort proof unless ok
    [["quinticGrade", "C4", 36, "rat"], ["octicGrade", "A4", 24, "real"]].each do |h, type, n, field|
      check_root_bound(proof, h, n, field)
      _, rank, roots = check_root_data(proof, h, type, n, "adjoint")
      point, det = check_cartan(proof, h, simple_operators(proof, h, n), rank, roots)
      law = proof[/^\+ #{h}\.rootDecomposition .*?(?=^\+ )/m]
      quotient = proof[/^\+ #{h}\.simpleQuotient .*?(?=^\+ )/m]
      abort "wrong source field" unless law&.include?("kill.weights.#{field}") && quotient &&
        quotient.include?("descent.dimension") == (field == "real")
      puts "#{type} regular #{point.map(&:to_i)}, #{roots.size} distinct roots, Cartan Gram determinant #{det}"
    end
    File.write(path, proof)
    out, ok, audit = run(satori, "--audit", "--no-cache", path)
    labels = proof.scan(/^\+ ([\w.]+)/).flatten
    abort out unless ok && out.scan(/^✓ (\w+\.[\w.]+) /).flatten == labels
    check_fundamental_failures(satori, path, proof, "quinticGrade")
    puts "Mixed ℚ and ℝ Cartan discovery, #{labels.size} proofs, #{(gen+audit).round(3)} s"
  end
end

def check_carriers(satori, path)
  check_small_cartan
  check_simplicity(satori, path)

  MINIMUM_CASES.take(2).each do |name, width, floor, n, _, type, strings|
    check_classical_minimum(width - 1, n)
    check_quotient_range(width - 1, floor, n)
    raw = File.read(File.join(__dir__, "tensor_#{name}.sat"))
    h = "#{name}Grade"
    shear = raw.sub(/:=.*/m) { |body| body.gsub(/\ba\b/, "(a+17*b)") }
    rotated = raw.tr("ℚ", "ℝ").sub(/:=.*/m) { |body| body.gsub(/\b[abc]\b/, "a" => "b", "b" => "c", "c" => "a") }
    scaled = raw.sub(/:=.*/m) { |body| body.gsub(/\b[ab]\b/, "a" => "(-3*b)", "b" => "(a/2)") }
    [raw, raw.tr("ℚ", "ℝ"), shear, rotated, scaled].each do |src|
      mode = [rotated, scaled].include?(src) ? "--bounds" : "--classified"
      File.write(path, src)
      proof, ok, gen = run(satori, "discover-extension", "--prove-input", mode, "--height", "1", path)
      abort proof unless ok
      abort "wrong interval" unless proof.include?("-- #{h} simple dimension bounds #{floor} to #{n}\n")
      field = src.include?("ℝ") ? "real" : "rat"
      quotient = proof[/^\+ #{h}\.simpleQuotient .*?(?=^\+ )/m]
      abort "missing unconditional quotient" unless quotient&.include?("cx.Link.#{field} mix o br n B P p") &&
        quotient.include?("cx.quotient.#{field} mix o c br L n D h v active") &&
        quotient.include?("0 < cx.codim P n ∧ cx.codim P n ≤ n") &&
        !quotient.match?(/cx\.recognition|carrier\.|factor\.|dyn\.|\(quotient :/)
      split = "cx.codim P n = n ∨ cx.codim P n + cx.codim P n = n"
      abort "wrong field for descent" unless quotient.include?(split) == (field == "real") &&
        quotient.include?("descent.dimension") == (field == "real")
      decomposition = proof[/^\+ #{h}\.rootDecomposition .*?(?=^\+ )/m]
      abort "missing unconditional decomposition" unless decomposition&.include?("torus.Decomposition n B P K T") &&
        decomposition.include?("kill.weights.#{field}") && decomposition.include?("torus.construct n B P") &&
        decomposition.include?("K (p h) (p h) ≠ complex.zero") &&
        !decomposition.match?(/recognition|shadow|carrier\.|dyn\.|factor\./)
      if mode == "--classified"
        check_root_bound(proof, h, n, field)
        abort "missing classification boundary" unless proof.include?("-- #{h} minimum assuming carrier.Matrix #{n}\n") &&
          proof.include?("exact carrier.detect n o") && proof.include?("carrier.Matrix n o (br e) (br h)") &&
          proof.include?("carrier.from_simple.") && proof.include?("(model : carrier.Model.") &&
          proof.include?("(small : #{floor} ≤ n → n < #{n} →") && proof.include?("pairing.model.") &&
          proof.include?("(quotient : #{floor} ≤ n → n < #{n} →") &&
          proof.include?("factor.bound.#{field} mix o br c L") &&
          proof.include?("cx.bound.#{field} mix o c br L n B P p Q zero theory") &&
          proof.include?("#{h}.simpleQuotient mix o c br L n D") &&
          proof.include?("factor.span g proj I n ∧ sl2.Dimension.real g zero (q+q) ∧ 52 ≤ q") &&
          proof.include?("-- #{h} excludes #{floor} to #{n-1} assuming a classified complex quotient") &&
          %w[classifiedBound representationBound smallBound factorBound rangeBound diagramBound rootBound].all? do |label|
            law = proof[/^\+ #{h}\.#{label} .*?(?=^  \w)/m]
            target = label == "factorBound" ? "#{n} ≤ q ∧ q ≤ n" : "#{n} ≤ n"
            law&.end_with?(" : #{target}\n") && law.include?(".sourceAction") && law.include?(".sourceBracket")
          end
      else
        abort "conditional result in bounds mode" if proof.match?(/carrier\.(?:Model|Matrix)|classifiedBound|representationBound|smallBound|factorBound|rangeBound|diagramBound|rootBound|\.recognition|minimum assuming/)
      end
      _, rank, roots = check_root_data(proof, h, type, n, "adjoint")
      ops = verify_simple_orbit(proof, h, n)
      point, det = check_cartan(proof, h, ops, rank, roots)
      puts "#{type} regular #{point.map(&:to_i)}, #{roots.size} distinct roots, Cartan Gram determinant #{det}" if src == raw
      check_carrier_weights(proof, h, ops, width, strings)
      labels = proof.scan(/^\+ ([\w.]+)/).flatten
      check_unitary(proof, labels, name, width)
      check_source_generators(proof, h, labels, width, n, floor: floor)
      check_simple_witness(labels, h, width, n)
      File.write(path, proof)
      out, ok, audit = run(satori, "--audit", "--no-cache", path)
      abort out unless ok && out.scan(/^✓ (\w+\.[\w.]+) /).flatten == labels
      chart = { shear => " shear", rotated => " permutation", scaled => " rescaling" }[src]
      unitary = width == 6 ? "su(4,3)" : "su(3,2)"
      puts "#{name} #{src[/[ℚℝ]/]}#{chart} #{mode} #{floor}..#{n} #{type} and #{unitary}, #{labels.size} proofs, #{(gen+audit).round(3)} s"
      next unless src == raw

      check_ambient_failures(satori, path, proof, h,
        "linearBound" => [" ≤ r\n", " < r\n"],
        "smallBound" => ["n < #{n} →", "n < #{n-1} →"],
        "factorBound" => ["#{n} ≤ q ∧ q ≤ n", "#{n+1} ≤ q ∧ q ≤ n"],
        "rangeBound" => ["52 ≤ q", "#{n-1} ≤ q"],
        "simpleQuotient" => ["cx.codim P n ≤ n", "cx.codim P n < n"],
        "diagramBound" => ["cx.recognition n zero", "cx.recognition (n+1) zero"],
        "rootDecomposition" => ["K (p h) (p h) ≠", "K (p h) (p h) ="],
        "cartanDecomposition" => ["rs.System n B P K T", "rs.System n B P K P"],
        "rootBound" => [" : #{n} ≤ n", " : #{n+1} ≤ n"],
        "regular#{roots.keys.first}" => [" = x ", " = 2*x "],
        "centralizer#{(ops.keys - roots.keys).first}" => [" = x ", " = 2*x "],
        "killingTrace" => [" = ", " = 1 + "],
        "killingDual1" => [" = a 1", " = a 2"],
        "abstractBound" => [" : #{floor} ≤ n", " : #{floor+1} ≤ n"],
        "representationBound" => [" : #{n} ≤ n", " : #{n+1} ≤ n"],
        "classifiedBound" => [" = o → x 1 = 0", " = o → x 1 = 1"],
        "restrict1" => [" = ", " = 1 + "])
      check_ambient_failures(satori, path, proof, "#{name}Unitary",
        "preserveIm" => [" = 0", " = 1"],
        "inverseRe1" => [" = u 1", " = 2*u 1"])
    end
  end
end

def check_unbounded(satori, path)
  out, ok, = run(satori, "discover-extension", "--unbounded", File.join(__dir__, "tensor_obstructions.sat"))
  abort out unless !ok && out.include?("trace obstruction")
  [%w[--unbounded --height 2], %w[--classified], %w[--bounds], %w[--prove-input --bounds --classified], %w[--prove-input --unbounded]].each do |opts|
    out, ok, = run(satori, "discover-extension", *opts, File.join(__dir__, "tensor_quad.sat"))
    abort out unless !ok && out.start_with?("usage:")
  end
  [["height5", %w[--unbounded --max-copies 1], "unbounded search reached height 5"],
   ["quad", %w[--unbounded --dimension 55], "quadGrade copies 5 unknowns 265 auxiliary 10 Jacobi 26235"],
   ["cubic", %w[--prove-impossible --copies 5], "+ discStab.noParity5 "],
   ["cubic", %w[--prove-impossible --copies 11], "+ discStab.noParity11 "]].each do |name, opts, expected|
    proof, ok, = run(satori, "discover-extension", *opts, File.join(__dir__, "tensor_#{name}.sat"))
    abort "missing #{expected}" unless ok && proof.include?(expected)
    check_root_data(proof, "quadGrade", "B5", 55, "adjoint") if name == "quad"
    if opts.last == "11"
      abort "ambiguous copy indices" unless proof.include?("(j1_11 :") && proof.include?("(j11_1 :")
    end
    File.write(path, proof)
    out, ok, = run(satori, "--audit", "--no-cache", path)
    abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == proof.scan(/^\+ ([\w.]+)/).flatten
    puts "#{name} #{expected.strip} audited"
  end
end
