# frozen_string_literal: true

require "tmpdir"

class Tempfile
  def self.create(basename = "", directory = nil, mode: 0, anonymous: false, **options)
    flags = mode | File::RDWR | File::CREAT | File::EXCL
    dir = directory || Dir.tmpdir
    file = Dir::Tmpname.create(basename, dir) do |name|
      File.open(name, flags, 0600, **options)
    end
    name = file.path
    original = file.stat
    if anonymous
      File.unlink(name)
      file.define_singleton_method(:path) { File.join(dir, "") }
    end
    return file unless block_given?
    begin
      yield file
    ensure
      begin
        if !anonymous && File.exist?(name)
          current = File.lstat(name)
          File.unlink(name) if current.dev == original.dev && current.ino == original.ino
        end
      ensure
        file.close
      end
    end
  end

  def self.open(*args, **options)
    temp = new(*args, **options)
    return temp unless block_given?
    begin
      yield temp
    ensure
      temp.close
    end
  end

  def initialize(basename = "", directory = nil, **options)
    @options = options
    @file = Tempfile.create(basename, directory, **options)
    @path = @file.path
    @original = @file.stat
  end

  def to_io
    @file
  end

  def path
    @path && @path.dup
  end
  alias to_path path

  def open
    _close
    @file = File.open(@path, "r+", **@options)
  end

  def _close
    @file.close
  end
  protected :_close

  def closed?
    @file.closed?
  end

  def close(remove = false)
    _close
    unlink if remove
    nil
  end

  def close!
    close(true)
  end

  def unlink
    return unless @path
    if File.exist?(@path)
      current = File.lstat(@path)
      File.unlink(@path) if current.dev == @original.dev && current.ino == @original.ino
    end
    @path = nil
  end
  alias delete unlink

  def size
    closed? ? File.size(@path) : @file.size
  end
  alias length size

  # Kernel also defines these methods, so method_missing cannot forward them.
  [:print, :printf, :puts, :putc, :gets, :readline, :readlines].each do |name|
    define_method(name) { |*args, **kw| @file.public_send(name, *args, **kw) }
  end

  def method_missing(name, *args, **kw, &block)
    @file.public_send(name, *args, **kw, &block)
  end

  def respond_to_missing?(name, private_methods = false)
    @file.respond_to?(name, private_methods)
  end
end
