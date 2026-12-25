# frozen_string_literal: true

# This file belongs to the evaluator. Neither search procedure receives the
# family, truth value, reference witness, random seed or the other solver's output.
module Blind
  Case = Struct.new(:family, :goal, :witness, :refutation) do
    def kind
      return "false" if refutation
      return "copy" if family == "explicit"
      witness ? "discovery" : "identity"
    end
  end

  # Vary the expression tree as well as the numeric parameters. Each side
  # contains both variables, with independently chosen internal operations.
  def self.tree(rng)
    nodes = ["x", "y", rng.rand(2..31).to_s, %w[x y].sample(random: rng)]
    while nodes.size > 1
      nodes.shuffle!(random: rng)
      op = %w[+ - * *].sample(random: rng)
      nodes << "(#{nodes.pop}#{op}#{nodes.pop})"
    end
    nodes.first
  end

  def self.generate(seed, count, extended: false)
    raise ArgumentError, "use 1 to 30 instances per family" unless (1..30).cover?(count)
    rng = Random.new(seed.to_i(16))
    pools = Hash.new { |h, k| h[k] = {} }
    # Deduplicate within each family, including the matched controls.
    until !pools.empty? && pools.values.all? { |p| p.size == count }
      a, b, c = (2..31).to_a.sample(3, random: rng)
      add = lambda do |family, goal, witness = nil, refutation = nil|
        pool = pools[family]
        pool[goal] = Case.new(family, goal, witness, refutation) if pool.size < count
      end

      square = "∀ x y : ℚ, (x+#{a}*y)^2 = x^2+#{2*a}*x*y+#{a*a}*y^2"
      add.call("expansion", square)
      add.call("perturbed", "#{square}+#{b}", nil, "intro h\n  have := h 0 0\n  grind")

      poly = tree(rng)
      add.call("explicit", "∃ f : ℚ → ℚ → ℚ, ∀ x y : ℚ, f x y = #{poly}", "fun x y => #{poly}")

      lhs = tree(rng)
      rhs = tree(rng)
      sign, undo = %w[+ -].shuffle(random: rng)
      add.call("residual", "∃ f : ℚ → ℚ → ℚ, ∀ x y : ℚ, f x y #{sign} #{lhs} = #{rhs}",
               "fun x y => #{rhs} #{undo} #{lhs}")

      op = %w[+ - *].sample(random: rng)
      add.call("implicit", "∃ f : ℚ → ℚ → ℚ, ∀ x y : ℚ, #{a}*(f x y+#{b}*x) = #{a}*(x#{op}y)+#{a*b}*x",
               "fun x y => x#{op}y")

      add.call("samples", "∃ f : ℚ → ℚ, f 0 = #{c} ∧ f 1 = #{a+b+c} ∧ f 2 = #{4*a+2*b+c}",
               "fun x => #{a}*x^2+#{b}*x+#{c}")
      add.call("conflict", "∃ f : ℚ → ℚ, f #{a} = #{b} ∧ f #{a} = #{c}", nil, "grind")
      add.call("difference", "∃ f : ℚ → ℚ, f 0 = #{c} ∧ (∀ x : ℚ, f (x+1) - f x = #{2*a}*x+#{a+b})",
               "fun x => #{a}*x^2+#{b}*x+#{c}")

      add.call("composition", "∃ f : ℚ → ℚ → ℚ, " \
               "(∀ x y z : ℚ, (1+#{a}*x)*((1+#{a}*y)*z) = (1+#{a}*f x y)*z) ∧ " \
               "(∀ x y z : ℚ, f (f x y) z = f x (f y z))", "fun x y => x+y+#{a}*x*y")

      add.call("translated_norm", "∃ f g : ℚ → ℚ → ℚ → ℚ → ℚ, ∀ x y u v : ℚ, " \
               "(f x y u v-#{b})^2+#{a}*(g x y u v)^2 = ((x-#{b})^2+#{a}*y^2)*((u-#{b})^2+#{a}*v^2)",
               "fun x y u v => (x-#{b})*(u-#{b})-#{a}*y*v+#{b}, fun x y u v => (x-#{b})*v+y*(u-#{b})")

      args = "(x+#{a}*y^2) (y+#{b}*(x+#{a}*y^2)^2)"
      add.call("inverse", "∃ f g : ℚ → ℚ → ℚ, ∀ x y : ℚ, f #{args} = x ∧ g #{args} = y",
               "fun u v => u-#{a}*(v-#{b}*u^2)^2, fun u v => v-#{b}*u^2")
    end

    if extended
      # New challenges use a separate stream. Adding families leaves the
      # original pilot's choices of coefficients and syntax trees intact.
      extra = Random.new(seed.to_i(16) ^ 0x71d3)
      (2..31).to_a.sample(count, random: extra).each do |a|
        b, c = (2..31).to_a.sample(2, random: extra)
        add.call("interval", "∃ z : ℚ, #{a}/3 < z ∧ z < #{a+2}/3", "#{a+1}/3")
        p = tree(extra)
        q = tree(extra)
        add.call("isolation", "∃ f : ℚ → ℚ → ℚ, ∀ x y : ℚ, #{p} - (f x y + #{q}) = x^5+#{a}*y",
                 "fun x y => #{p} - (x^5+#{a}*y) - #{q}")
        add.call("coupled", "∃ f g : ℚ → ℚ → ℚ, ∀ x y : ℚ, " \
                 "f x y + #{a}*g x y = #{p} ∧ f x y - g x y = #{q}",
                 "fun x y => (#{p}+#{a}*#{q})/#{a+1}, fun x y => (#{p}-#{q})/#{a+1}")

        u = "(x+#{a}*y^2+#{b})"
        v = "(#{c}*#{u}+y)"
        add.call("mixed_inverse", "∃ f g : ℚ → ℚ → ℚ, ∀ x y : ℚ, y = f #{u} #{v} ∧ g #{u} #{v} = x",
                 "fun u v => v-#{c}*u, fun u v => u-#{b}-#{a}*(v-#{c}*u)^2")
        add.call("right_inverse", "∃ f g : ℚ → ℚ → ℚ, ∀ x y : ℚ, " \
                 "f x y + #{a}*(g x y)^2 = x ∧ g x y + #{b}*(f x y+#{a}*(g x y)^2)^2 = y",
                 "fun x y => x-#{a}*(y-#{b}*x^2)^2, fun x y => y-#{b}*x^2")
        add.call("singular", "∃ f : ℚ → ℚ → ℚ, ∀ x y : ℚ, f (x+y) (#{a}*(x+y)) = x", nil,
                 "intro h\n  obtain ⟨f, h⟩ := h\n  have := h 0 1\n  have := h 1 0\n  grind")
      end
    end

    cases = {}
    pools.values.flat_map(&:values).shuffle(random: rng).each_with_index do |item, i|
      cases[format("problem.c%03d", i + 1)] = item
    end
    cases
  end
end
