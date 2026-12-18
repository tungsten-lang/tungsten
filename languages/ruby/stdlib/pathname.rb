# Path arithmetic is lexical. Only methods such as realpath consult the
# filesystem, so a relative path can also describe a file not created yet.
class Pathname
  include Comparable

  def initialize(path)
    @path = File.path(path).dup
  end

  def to_s
    @path.dup
  end
  alias to_path to_s

  def inspect
    "#<#{self.class}:#{@path}>"
  end

  def ==(other)
    other.is_a?(Pathname) && @path == other.to_path
  end
  alias eql? ==

  def hash
    @path.hash
  end

  def <=>(other)
    return nil unless other.is_a?(Pathname)
    @path.tr("/", "\0") <=> other.to_path.tr("/", "\0")
  end

  def absolute?
    File.absolute_path?(@path)
  end

  def relative?
    !absolute?
  end

  def root?
    !@path.empty? && @path.delete("/").empty?
  end

  def self.pwd
    new(Dir.pwd)
  end

  def self.glob(pattern, flags = 0, **options)
    paths = Dir.glob(pattern, flags, **options)
    return paths.map { |p| new(p) } unless block_given?
    paths.each { |p| yield new(p) }
    nil
  end

  def glob(pattern, flags = 0)
    paths = Dir.glob(pattern, flags, base: @path)
    return paths.map { |p| self + p } unless block_given?
    paths.each { |p| yield self + p }
    nil
  end

  def +(other)
    tail = File.path(other)
    return self.class.new(tail) if tail.start_with?("/")
    head = @path
    while tail == "." || tail.start_with?("./") || tail == ".." || tail.start_with?("../")
      if tail.start_with?("..")
        break if head == "." || head.empty? || File.basename(head) == ".."
        head = File.dirname(head)
      end
      tail = tail.partition("/").last
    end
    return self.class.new(head) if tail.empty?
    return self.class.new(tail) if head == "." || head.empty?
    self.class.new(File.join(head, tail))
  end
  alias / +

  def join(*parts)
    parts.reduce(self) { |path, part| path + part }
  end

  def parent
    self + ".."
  end

  def cleanpath
    names = []
    @path.split("/").each do |name|
      next if name.empty? || name == "."
      if name == ".."
        if !names.empty? && names.last != ".."
          names.pop
          next
        end
        next if absolute?
      end
      names << name
    end
    path = (absolute? ? "/" : "") + names.join("/")
    self.class.new(path.empty? ? "." : path)
  end

  def relative_path_from(base)
    origin = self.class.new(base)
    raise ArgumentError, "different prefix" unless origin.absolute? == absolute?
    from = origin.cleanpath.to_s.split("/").reject { |s| s.empty? || s == "." }
    to = cleanpath.to_s.split("/").reject { |s| s.empty? || s == "." }
    while !from.empty? && from.first == to.first
      from.shift
      to.shift
    end
    raise ArgumentError, "base directory has .." if from.first == ".."
    result = ([".."] * from.length + to).join("/")
    self.class.new(result.empty? ? "." : result)
  end

  def sub(*args, &block)
    self.class.new(@path.sub(*args, &block))
  end

  def realpath(base = nil)
    self.class.new(File.realpath(@path, base))
  end

  def realdirpath(base = nil)
    self.class.new(File.realdirpath(@path, base))
  end

  def empty?
    File.directory?(@path) ? Dir.empty?(@path) : File.empty?(@path)
  end

  def birthtime
    File.birthtime(@path)
  end
end

module Kernel
  def Pathname(path)
    path.is_a?(::Pathname) ? path : ::Pathname.new(path)
  end
  module_function :Pathname
end
