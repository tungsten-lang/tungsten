# The initial ARGF consumes ARGV itself. Additional instances own their list
# of names. Keep the last file after EOF for #file and #filename, and delay
# opening its successor until the next read (in particular after #skip).
ARGF = Class.new do
  include Enumerable

  attr_reader :argv, :lineno
  attr_accessor :inplace_mode

  def initialize(*names)
    @argv = names
    @lineno = 0
    @started = false
    @active = false
    @binary = false
  end

  def to_s
    "ARGF"
  end
  alias inspect to_s

  def file
    advance
    @file
  end
  alias to_io file

  def filename
    advance
    @filename
  end
  alias path filename

  def closed?
    file.closed?
  end

  def close
    advance
    finish
    self.lineno = 0
    self
  end

  def skip
    finish if @active
    self
  end

  def binmode
    @binary = true
    file.binmode
    self
  end

  def binmode?
    @binary
  end

  def set_encoding(*args, **options)
    file.set_encoding(*args, **options)
    @encoding = args
    @options = options
    self
  end

  def external_encoding
    file.external_encoding
  end

  def internal_encoding
    file.internal_encoding
  end

  def lineno=(number)
    @lineno = Integer(number)
    $. = @lineno
  end

  def fileno
    current.fileno
  end
  alias to_i fileno

  def pos
    current.pos
  end
  alias tell pos

  def pos=(offset)
    current.pos = offset
  end

  def seek(*args)
    current.seek(*args)
  end

  def rewind
    io = current
    self.lineno = @lineno - io.lineno
    io.rewind
  end

  def eof?
    file.eof?
  end
  alias eof eof?

  def gets(*args, **kw)
    while advance
      line = @file.gets(*args, **kw)
      if line
        self.lineno = @lineno + 1
        return line
      end
      finish
    end
    nil
  end

  def readline(*args, **kw)
    gets(*args, **kw) || raise(EOFError, "end of file reached")
  end

  def each_line(*args, **kw)
    return enum_for(:each_line, *args, **kw) unless block_given?
    while (line = gets(*args, **kw))
      yield line
    end
    self
  end
  alias each each_line

  def readlines(*args, **kw)
    lines = []
    each_line(*args, **kw) { |line| lines << line }
    lines
  end
  alias to_a readlines

  def getc
    read_one(:getc)
  end

  def getbyte
    read_one(:getbyte)
  end

  def readchar
    getc || raise(EOFError, "end of file reached")
  end

  def readbyte
    getbyte || raise(EOFError, "end of file reached")
  end

  def each_byte
    return enum_for(:each_byte) unless block_given?
    while (b = getbyte)
      yield b
    end
    self
  end

  def each_char
    return enum_for(:each_char) unless block_given?
    while (c = getc)
      yield c
    end
    self
  end

  def each_codepoint
    return enum_for(:each_codepoint) unless block_given?
    each_char { |c| yield c.ord }
    self
  end

  def read(length = nil, buffer = nil)
    buffer.clear if buffer
    result = buffer
    remaining = length.nil? ? nil : Integer(length)
    while advance
      data = @file.read(remaining)
      if data
        if result
          result << data
        else
          result = data
        end
        if remaining
          remaining -= data.bytesize
          break if remaining == 0
        end
      end
      finish
    end
    return nil if length && length != 0 && (result.nil? || result.empty?)
    result || ""
  end

  def readpartial(length, buffer = nil)
    partial(:readpartial, length, buffer, true)
  end

  def read_nonblock(length, buffer = nil, exception: true)
    partial(:read_nonblock, length, buffer, exception)
  end

  private

  def current
    raise ArgumentError, "no stream" unless advance
    @file
  end

  def advance
    return true if @active
    return false if @started && @argv.empty?
    @filename = @argv.empty? ? "-" : @argv.shift
    @started = true
    @standard = @filename == "-"
    @file = @standard ? $stdin : File.open(@filename, "r")
    @file.binmode if @binary
    @file.set_encoding(*@encoding, **@options) if @encoding
    start_edit if @inplace_mode && !@standard
    @active = true
  end

  def start_edit
    # Create the new output exclusively. Do not replace the input until
    # the corresponding stream has been written and closed.
    @temporary = "#{@filename}.#{$$}.tmp"
    @output = File.open(@temporary, "wx", @file.stat.mode & 0777)
    @saved_stdout = $stdout
    $stdout = @output
  end

  def finish
    return unless @active
    @active = false
    @file.close unless @standard
    if @output
      $stdout = @saved_stdout
      @output.close
      @output = nil
      File.rename(@filename, @filename + @inplace_mode) unless @inplace_mode.empty?
      File.rename(@temporary, @filename)
    end
  end

  def read_one(method)
    while advance
      item = @file.send(method)
      return item if item
      finish
    end
    nil
  end

  def partial(method, length, buffer, exception)
    buffer.clear if buffer
    if advance
      begin
        if method == :readpartial
          return @file.readpartial(length, buffer)
        end
        result = @file.read_nonblock(length, buffer, exception: exception)
        return result unless result.nil?
      rescue EOFError
        # A boundary between files is a short read. Only exhaustion of
        # the last file is EOF for the entire stream.
      end
      finish
      return buffer || "" unless @argv.empty?
    end
    raise EOFError, "end of file reached" if exception
    nil
  end
end.new

ARGF.instance_variable_set(:@argv, ARGV)
ARGF.inplace_mode = $-i
