# Discover installed gems without evaluating the gemspec's Ruby code.
# RubyGems writes a stub header in each installed specification with the
# name, version, platform and NUL-separated require paths.
require "rbconfig"

module Gem
  class Exception < RuntimeError
  end

  class GemNotFoundException < Exception
  end

  class << self
    attr_writer :configuration

    def configuration
      return @configuration if @configuration
      require "rubygems/util"
      require "rubygems/defaults"
      require "rubygems/win_platform"
      require "rubygems/config_file"
      @configuration = ConfigFile.new([])
    end
  end

  def self.dir
    ENV["GEM_HOME"] || File.join(RbConfig::TOPDIR, "lib", "ruby", "gems", RUBY_VERSION.sub(/\d+\z/, "0"))
  end

  def self.path
    [dir, *ENV.fetch("GEM_PATH", "").split(File::PATH_SEPARATOR)].uniq
  end

  def self.default_specifications_dir
    File.join(dir, "specifications", "default")
  end

  def self.load_path_insert_index
    $LOAD_PATH.index { |path| path.start_with?(RbConfig::TOPDIR + "/") } || $LOAD_PATH.length
  end

  class BasicSpecification
  end

  class Specification < BasicSpecification
    attr_reader :name, :version, :require_paths, :full_gem_path, :bindir, :executables

    def self.each_spec(dirs)
      return enum_for(:each_spec, dirs) unless block_given?
      dirs.each do |dir|
        Dir.glob(File.join(dir, "*.gemspec")).each do |file|
          source = File.read(file)
          header = source.lines.find { |line| line.start_with?("# stub: ") }
          next unless header
          name, version, platform, paths = header.delete_prefix("# stub: ").chomp.split(" ", 4)
          next unless name && version && platform
          yield new(file, source, name, version, paths)
        end
      end
    end

    def initialize(file, source, name, version, paths)
      @name = name
      @version = version
      @require_paths = paths ? paths.split("\0") : ["lib"]
      dir = File.dirname(file)
      dir = File.dirname(dir) if File.basename(dir) == "default"
      @full_gem_path = File.join(File.dirname(dir), "gems", File.basename(file, ".gemspec"))
      @bindir = source[/\.bindir\s*=\s*["']([^"']+)["']/, 1] || "bin"
      list = source[/\.executables\s*=\s*\[([^\]]*)\]/, 1]
      @executables = list ? list.scan(/["']([^"']+)["']/).flatten : []
    end

    def self.find_by_name(name, version = nil)
      dirs = Gem.path.flat_map do |base|
        [File.join(base, "specifications"), File.join(base, "specifications", "default")]
      end
      found = []
      each_spec(dirs) do |spec|
        next unless spec.name == name
        next if version && spec.version != version.to_s
        found << spec
      end
      raise GemNotFoundException, "Could not find '#{name}' in #{Gem.path.join(File::PATH_SEPARATOR)}" if found.empty?
      found.max_by { |spec| spec.version.split(".").map(&:to_i) }
    end

    def activate
      dirs = require_paths.map { |dir| File.join(full_gem_path, dir) } - $LOAD_PATH
      return false if dirs.empty?
      $LOAD_PATH.insert(Gem.load_path_insert_index, *dirs)
      true
    end
  end

  def self.bin_path(name, executable, version = nil)
    spec = Specification.find_by_name(name, version)
    path = File.join(spec.full_gem_path, spec.bindir, executable)
    unless spec.executables.include?(executable) && File.file?(path)
      raise GemNotFoundException, "can't find executable #{executable} for gem #{name}"
    end
    path
  end
end

module Kernel
  def gem(name, version = nil)
    Gem::Specification.find_by_name(name, version).activate
  end
  private :gem
end
