module Tungsten
  module Target
    ARCH_ALIASES = { "amd64" => "x86_64", "intel" => "x86_64", "aarch64" => "arm64" }.freeze
    KNOWN_OS     = %w[macos linux windows freebsd].freeze
    KNOWN_ARCH   = %w[x86_64 arm64].freeze

    def self.current
      @current ||= detect
    end

    def self.current=(target)
      @current = target
    end

    def self.reset!
      @current = nil
    end

    def self.detect
      os = case RUBY_PLATFORM
           when /darwin/i  then "macos"
           when /linux/i   then "linux"
           when /mingw|mswin/i then "windows"
           when /freebsd/i then "freebsd"
           end
      arch = case RUBY_PLATFORM
             when /x86_64|amd64/i  then "x86_64"
             when /arm64|aarch64/i then "arm64"
             end
      features = detect_features(os, arch)
      if os == "macos" && arch == "arm64" && ENV["TUNGSTEN_TARGET"].to_s.empty? &&
         ENV["TUNGSTEN_MARCH_ARGS"] == "-mcpu=apple-m3" && `sysctl -n machdep.cpu.brand_string`.strip == "Apple M3 Max"
        features << "apple_m3_max"
      end
      { os: os, arch: arch, features: features }
    end

    def self.detect_features(os, arch)
      features = []
      if os == "linux"
        features << "io_uring" if File.exist?("/proc/sys/kernel/io_uring_disabled") || File.exist?("/proc/sys/kernel/io_uring_group")
      end
      if os == "macos"
        features << "metal" if File.exist?("/System/Library/Frameworks/Metal.framework/Metal")
      end
      if arch == "arm64"
        march = ENV["TUNGSTEN_MARCH_ARGS"].to_s
        cssc = false
        march.split.each do |flag|
          base, *modifiers = flag.split("+")
          if base.start_with?("-mcpu=")
            chip = base.delete_prefix("-mcpu=")
            cssc = %w[apple-a19 apple-a20].include?(chip) || chip[/\Aapple-m(\d+)\z/, 1].to_i >= 5
          end
          modifiers.each do |feature|
            cssc = true if feature == "cssc"
            cssc = false if feature == "nocssc"
          end
        end
        features << "cssc" if cssc
      end
      features
    rescue
      features
    end

    def self.matches?(predicate, capabilities, target = current)
      evaluate_predicate(predicate, target) &&
        capabilities.all? { |cap| target[:features].include?(cap) }
    end

    def self.evaluate_predicate(node, target)
      case node
      when AST::TargetDesignator
        name = normalize(node.name)
        target[:os] == name || target[:arch] == name
      when AST::TargetAnd
        evaluate_predicate(node.left, target) && evaluate_predicate(node.right, target)
      when AST::TargetOr
        evaluate_predicate(node.left, target) || evaluate_predicate(node.right, target)
      when AST::TargetNot
        !evaluate_predicate(node.expression, target)
      else
        false
      end
    end

    def self.normalize(name)
      ARCH_ALIASES.fetch(name, name)
    end
  end
end
