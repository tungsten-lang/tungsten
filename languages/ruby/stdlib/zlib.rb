require "zlib.so"
require "stringio"

module Zlib
  MAX_WBITS = 15
  DEF_MEM_LEVEL = 8
  DEFAULT_STRATEGY = 0
  FILTERED = 1
  HUFFMAN_ONLY = 2
  RLE = 3
  FIXED = 4
  NO_FLUSH = 0
  SYNC_FLUSH = 2
  FULL_FLUSH = 3
  FINISH = 4
  BINARY = 0
  ASCII = 1
  UNKNOWN = 2

  class NeedDict < Error
  end

  def self.zlib_version
    ZLIB_VERSION
  end

  class ZStream
    CHUNK_SIZE = 16384
    attr_reader :total_in, :total_out, :adler, :data_type

    def initialize(compress, bits, level, mem_level, strategy)
      @pending = "".b
      @input = "".b
      @tail = "".b
      @total_in = @total_out = 0
      @adler = 1
      @data_type = UNKNOWN
      @compress = compress
      @finished = false
      @closed = false
      code = Zlib.__stream_start(self, compress, bits, level, mem_level, strategy)
      raise StreamError, "stream error" unless code.zero?
    end

    def close
      check_open
      Zlib.__stream_end(self)
      @closed = true
      nil
    end
    alias end close

    def closed?
      @closed
    end
    alias ended? closed?

    def finished?
      @finished
    end
    alias stream_end? finished?

    def avail_in
      @input.bytesize
    end

    def avail_out
      @pending.empty? ? 0 : CHUNK_SIZE - (@pending.bytesize % CHUNK_SIZE)
    end

    def flush_next_out
      check_open
      result = @pending
      @pending = "".b
      result
    end

    def flush_next_in
      check_open
      result = @input
      @input = "".b
      result
    end

    def set_dictionary(dictionary)
      check_open
      code = Zlib.__stream_dictionary(self, dictionary)
      raise DataError, "incorrect dictionary" unless code.zero?
      dictionary
    end

    def <<(string)
      process(string, string.nil? ? FINISH : NO_FLUSH)
      self
    end

    def finish(&block)
      process(nil, FINISH)
      @pending << @tail
      @tail = "".b
      output(true, &block)
    end

    private

    def check_open
      raise Error, "stream is not ready" if @closed
    end

    def process(value, mode)
      check_open
      if @finished
        if @compress
          raise StreamError, "stream error" if value
        elsif value
          @tail << value.b
        end
        return
      end
      data = value.nil? ? "".b : String.try_convert(value)
      raise TypeError, "expected String" unless data
      data = @input + data.b unless @input.empty?
      result = Zlib.__stream_run(self, data, mode)
      code, bytes, remaining, @total_in, @total_out, @adler, @data_type = result
      @pending << bytes
      @input = remaining.zero? ? "".b : data.byteslice(-remaining, remaining)
      case code
      when 1
        @finished = true
        @tail << flush_next_in
      when 2
        raise NeedDict, "need dictionary"
      when -2
        raise StreamError, "stream error"
      when -3
        raise DataError, "data error"
      when -5
        raise BufError, "buffer error" if mode == FINISH
      when 0
        raise BufError, "buffer error" if mode == FINISH
      else
        raise Error, "zlib error #{code}"
      end
    end

    # Remove each chunk before yielding. A break or exception leaves the
    # unconsumed bytes available to the next call, including #finish.
    def output(flush)
      return flush_next_out unless block_given?
      until @pending.empty?
        break if !flush && @pending.bytesize < CHUNK_SIZE
        yield @pending.slice!(0, CHUNK_SIZE)
      end
      nil
    end
  end

  class Deflate < ZStream
    def initialize(level = DEFAULT_COMPRESSION, bits = MAX_WBITS, memory = DEF_MEM_LEVEL, strategy = DEFAULT_STRATEGY)
      super(true, bits, level, memory, strategy)
    end

    def self.deflate(data, level = DEFAULT_COMPRESSION, &block)
      stream = new(level)
      begin
        stream.deflate(data, FINISH, &block)
      ensure
        stream.close
      end
    end

    def deflate(data, flush = NO_FLUSH, &block)
      process(data, data.nil? ? FINISH : flush)
      output(@finished || flush != NO_FLUSH, &block)
    end

    def flush(mode = SYNC_FLUSH)
      deflate("".b, mode)
    end

    def params(level, strategy)
      check_open
      code, bytes = Zlib.__stream_params(self, level, strategy)
      raise StreamError, "stream error" unless code.zero?
      @pending << bytes
      nil
    end
  end

  class Inflate < ZStream
    def initialize(bits = MAX_WBITS)
      super(false, bits, DEFAULT_COMPRESSION, DEF_MEM_LEVEL, DEFAULT_STRATEGY)
    end

    def self.inflate(data, &block)
      stream = new
      begin
        stream << data
        stream.finish(&block)
      ensure
        stream.close
      end
    end

    def inflate(data, &block)
      process(data, data.nil? ? FINISH : NO_FLUSH)
      output(@finished, &block)
    end
  end
end

module Zlib
  class GzipFile
    class Error < Zlib::Error
    end

    def self.wrap(io, *args, **options)
      file = new(io, *args, **options)
      return file unless block_given?
      begin
        yield file
      ensure
        file.close
      end
    end

    def self.open(path, *args, **options, &block)
      io = File.open(path, self <= GzipReader ? "rb" : "wb")
      begin
        wrap(io, *args, **options, &block)
      rescue Exception
        io.close
        raise
      end
    end

    def closed?
      @closed
    end

    def finish
      return if closed?
      begin
        finish_stream
      ensure
        @closed = true
        @stream.close
      end
      @io
    end

    def close
      return if closed?
      begin
        finish
      ensure
        @io.close
      end
    end

    def to_io
      check_open
      @io
    end

    def mtime
      check_open
      @mtime
    end

    def orig_name
      check_open
      @orig_name&.dup
    end

    def comment
      check_open
      @comment&.dup
    end

    def crc
      check_open
      @stream.adler
    end

    private

    def check_open
      raise Error, "closed gzip stream" if @closed
    end
  end

  class GzipWriter < GzipFile
    attr_reader :pos, :level
    alias tell pos

    def initialize(io, level = DEFAULT_COMPRESSION, strategy = DEFAULT_STRATEGY)
      @io = io
      @pos = 0
      @level = level
      @mtime = Time.at(0)
      @closed = @header_written = false
      @stream = Deflate.new(level, MAX_WBITS + 16, DEF_MEM_LEVEL, strategy)
    end

    def mtime=(time)
      check_header
      @mtime = Time.at(time.to_i)
      @time_set = true
      time
    end

    def orig_name=(name)
      check_header
      @orig_name = String.try_convert(name).b.partition("\0").first
    end

    def comment=(comment)
      check_header
      @comment = String.try_convert(comment).b.partition("\0").first
    end

    def write(*values)
      check_open
      count = 0
      values.each do |value|
        data = value.to_s
        emit(@stream.deflate(data))
        @pos += data.bytesize
        count += data.bytesize
      end
      count
    end

    def <<(value)
      write(value)
      self
    end

    def flush(mode = SYNC_FLUSH)
      check_open
      emit(@stream.flush(mode))
      @io.flush if @io.respond_to?(:flush)
      self
    end

    private

    def check_header
      check_open
      raise GzipFile::Error, "header is already written" if @header_written
    end

    # libz supplies the framing and checksum. Insert Ruby's optional
    # zero-terminated fields before the first compressed byte.
    def emit(bytes)
      return if bytes.empty?
      unless @header_written
        @mtime = Time.now unless @time_set
        bytes[4, 4] = [@mtime.to_i].pack("V")
        extra = "".b
        if @orig_name
          bytes.setbyte(3, bytes.getbyte(3) | 8)
          extra << @orig_name << "\0"
        end
        if @comment
          bytes.setbyte(3, bytes.getbyte(3) | 16)
          extra << @comment << "\0"
        end
        bytes[10, 0] = extra unless extra.empty?
        @header_written = true
      end
      @io.write(bytes)
    end

    def finish_stream
      emit(@stream.finish)
    end
  end

  class GzipReader < GzipFile
    include Enumerable
    attr_reader :external_encoding, :unused
    attr_accessor :lineno

    def initialize(io, external_encoding: Encoding.default_external, encoding: nil)
      @io = io
      @external_encoding = Encoding.find(encoding || external_encoding)
      @closed = false
      start_reader
    end

    def rewind
      check_open
      @io.seek(-@compressed, IO::SEEK_CUR)
      @stream.close
      start_reader
      0
    end

    def pos
      check_open
      @offset + @buffer.pos
    end
    alias tell pos

    def eof?
      fill(1)
      @buffer.eof?
    end
    alias eof eof?

    def read(length = nil, out = nil)
      fill(length)
      result = @buffer.read(length)
      if out
        out.replace(result || "".b)
        return result && out
      end
      result
    end

    def readpartial(length, out = nil)
      fill(1) if length > 0
      @buffer.readpartial(length, out)
    end

    def getbyte
      fill(1)
      @buffer.getbyte
    end

    def getc
      fill(1)
      fill(4) if !@stream.finished? && @buffer.string.bytesize - @buffer.pos < 4
      @buffer.getc
    end

    def ungetbyte(value)
      check_open
      return if value.nil?
      data = value.is_a?(Integer) ? (value & 255).chr : value
      @offset -= data.bytesize - @buffer.pos if data.bytesize > @buffer.pos
      @buffer.ungetbyte(data)
    end

    def ungetc(value)
      ungetbyte(value.is_a?(Integer) ? value.chr(@external_encoding) : value)
    end

    def gets(*args, **options)
      separator = args.empty? || args.first.is_a?(Integer) ? $/ : args.first
      if separator.nil?
        fill(nil)
      else
        delimiter = separator.empty? ? "\n\n" : separator
        fill(1)
        while !@stream.finished? && !@buffer.string.b.index(delimiter.b, @buffer.pos)
          pump
        end
      end
      line = @buffer.gets(*args, **options)
      @lineno += 1 if line
      if line && separator == ""
        line = line.sub(/\n{3,}\z/, "\n\n")
        @buffer.getbyte while !eof? && @buffer.string.getbyte(@buffer.pos) == 10
      end
      line
    end

    def each_line(*args, **options)
      return enum_for(:each_line, *args, **options) unless block_given?
      while (line = gets(*args, **options))
        yield line
      end
      self
    end
    alias each each_line

    def each_byte
      return enum_for(:each_byte) unless block_given?
      while (byte = getbyte)
        yield byte
      end
      self
    end

    def each_char
      return enum_for(:each_char) unless block_given?
      while (char = getc)
        yield char
      end
      self
    end

    private

    def start_reader
      @compressed = @offset = @lineno = 0
      @unused = nil
      @buffer = StringIO.new("".b.force_encoding(@external_encoding))
      @stream = Inflate.new(MAX_WBITS + 16)
      begin
        header = "".b
        header << read_chunk while header.bytesize < 10
        raise GzipFile::Error, "not in gzip format" unless header.start_with?("\x1f\x8b\x08".b)
        @mtime = Time.at(header.byteslice(4, 4).unpack1("V"))
        flags = header.getbyte(3)
        index = 10
        if flags & 4 != 0
          header << read_chunk while header.bytesize < 12
          index += 2 + header.byteslice(10, 2).unpack1("v")
        end
        [8, 16].each do |bit|
          next if flags & bit == 0
          header << read_chunk until header.index("\0", index)
          stop = header.index("\0", index)
          field = header.byteslice(index, stop - index)
          if bit == 8
            @orig_name = field
          else
            @comment = field
          end
          index = stop + 1
        end
        pump(header)
      rescue Exception
        @stream.close
        raise
      end
    end

    def read_chunk
      bytes = @io.read(16384)
      raise GzipFile::Error, "unexpected end of file" if !bytes || bytes.empty?
      @compressed += bytes.bytesize
      bytes.b
    end

    def pump(data = read_chunk)
      output = @stream.inflate(data)
      @buffer.string << output.force_encoding(@external_encoding)
      if @stream.finished?
        rest = @stream.finish
        @unused = rest unless rest.empty?
      end
    end

    def fill(length)
      check_open
      return if @stream.finished? || (length && @buffer.string.bytesize - @buffer.pos >= length)
      # Retain only unread bytes across refills. Position is in uncompressed bytes.
      @offset += @buffer.pos
      @buffer = StringIO.new(@buffer.read)
      pump until @stream.finished? || (length && @buffer.string.bytesize >= length)
    end

    def finish_stream
      @buffer.close
    end
  end
end
