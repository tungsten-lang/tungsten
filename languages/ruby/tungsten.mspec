# MSpec leaves these implementation-specific helpers undefined for engines
# it does not know. Use the actual immediate Integer range from the VM.
require "mspec"
require "rbconfig/sizeof"

if RUBY_ENGINE == "tungsten-ruby"
  # The CLI already selected stats for this MSpec process. Keep WIRE
  # enabled in RUBY_EXE children without adding diagnostics to outputs
  # that specs compare byte for byte.
  ENV["TUNGSTEN_RUBY_WIRE"] = "1" if ENV["TUNGSTEN_RUBY_WIRE"] == "stats"

  # The C API helper defaults to a persistent directory in the spec tree.
  # Its timestamp checks miss changes in the adapter and nested headers.
  # Build in the temporary directory beside this run's other extensions.
  OBJDIR = File.join(ENV["TUNGSTEN_RUBY_EXTDIR"], "spec") if ENV["TUNGSTEN_RUBY_EXTDIR"]

  # Some ruby_bug examples call this matcher only on non-MRI engines.
  # The bundled mspec lacks it. Keep the class and message assertions.
  unless respond_to?(:raise_consistent_error, true)
    def raise_consistent_error(*args, &block)
      raise_error(*args, &block)
    end
  end

  def fixnum_max
    RbConfig::LIMITS.fetch("FIXNUM_MAX")
  end

  def fixnum_min
    RbConfig::LIMITS.fetch("FIXNUM_MIN")
  end
end
