# frozen_string_literal: true

# Optional interleaved comparison with the previous two Tungsten binaries.
# Without DISPATCH_BASELINE keep the original 12-round permutation schedule.
class DispatchPrograms
  attr_reader :names

  def initialize(dir)
    @paths = %w[cinder clang blood].to_h { |name| [name, File.join(dir, name)] }
    @baseline = ENV["DISPATCH_BASELINE"]
    if @baseline
      %w[cinder clang].each { |name| @paths["old_#{name}"] = File.join(@baseline, File.basename(dir), name) }
    end
    @names = @paths.keys
  end

  def rounds
    0..(@baseline ? 20 : 12)
  end

  def order(round, receivers: false)
    names = receivers ? @names - ["blood"] : @names
    unless @baseline
      permutations = names.permutation.to_a
      return permutations[(round - 1) % permutations.size]
    end

    cycle, start = (round - 1).divmod(names.size)
    names = names.reverse if cycle.odd?
    names.rotate(start)
  end

  def fetch(name)
    @paths.fetch(name)
  end
end
