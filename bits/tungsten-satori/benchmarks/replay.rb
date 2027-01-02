# frozen_string_literal: true

# These benchmarks supply one bare theorem per paragraph. Search may add
# indented proof steps, but must leave the question and imports intact.
module SatoriReplay
  def self.preserves?(source, proof)
    inputs = source.rstrip.split(/\n\n+/)
    outputs = proof.rstrip.split(/\n\n+/)
    return false unless inputs.size == outputs.size

    inputs.zip(outputs).all? do |input, output|
      next input == output unless input.match?(/^\+ /)

      prefix = "#{input.rstrip}\n"
      next false unless output.start_with?(prefix)

      steps = output.delete_prefix(prefix)
      steps.match?(/\A  \S/) && steps.lines.all? { |line| line.start_with?("  ") }
    end
  end

  # Match the rules allowed for automation in Session. An admitted theorem
  # or a named axiom can have a successful check and still earns no credit.
  def self.trusted?(line)
    return false unless line&.start_with?("✓ ")

    _, separator, tags = line.chomp.partition("   [")
    separator.empty? || (tags.end_with?("]") &&
      (tags.chop.split(", ") - %w[oracle:arith oracle:ring oracle:sat]).empty?)
  end
end
