# frozen_string_literal: true

# The only search input besides the Lean goal is the arity of each existential.
# No coefficients, families, reference programs or Satori scripts enter here.
module Blind
  def self.candidates(arity, single)
    args = Array.new(arity) { |i| "x#{i}" }
    terms = %w[0 1 (-1)] + args
    if single
      terms.concat(args.map { |x| "-#{x}" })
      args.product(args).each do |x, y|
        terms << "#{x} - #{y}" unless x == y
        next if x > y
        terms << "#{x} + #{y}" << "#{x} * #{y}"
      end
    end
    terms.map { |t| arity.zero? ? t : "(fun #{args.join(' ')} => #{t})" }
  end

  def self.baseline(arities)
    steps = ["  first", "  | grind"]
    unless arities.empty?
      %w[Eq.refl Rat.sub_add_cancel Rat.add_sub_cancel].each do |lemma|
        steps << "  | (#{'apply Exists.intro; ' * arities.size}intros; apply #{lemma}; done)"
      end
      first, *rest = arities.map { |n| candidates(n, arities.size == 1) }
      first.product(*rest).each do |w|
        steps << "  | (refine ⟨#{w.join(', ')}, ?_⟩; grind)"
      end
    end
    # Exactly the residual 'unsolved goals' diagnostic means no proof.
    (steps << "  | skip").join("\n")
  end
end
