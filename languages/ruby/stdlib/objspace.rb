require "objspace.so"
require "json"

module ObjectSpace
  class << self
    def memsize_of_all(*filter)
      total = 0
      each_object(*filter) { |obj| total += memsize_of(obj) }
      total
    end

    def dump(obj, output: :string)
      buffer = dump_destination(output)
      buffer << dump_line(obj)
      buffer
    end

    def dump_all(output: :file)
      buffer = dump_destination(output)
      each_object { |obj| buffer << dump_line(obj) }
      buffer
    end

    private

    def dump_destination(output)
      case output
      when :string then +""
      when :stdout then $stdout
      when :file, nil
        require "tempfile"
        Tempfile.create("ruby-heap")
      when IO then output
      else raise ArgumentError, "wrong output option"
      end
    end

    def dump_line(obj)
      location = "0x" + obj.__id__.to_s(16)
      entry = { "address" => location, "memsize" => memsize_of(obj) }
      case obj
      when String
        entry["type"] = "STRING"
        entry["bytesize"] = obj.bytesize
        entry["encoding"] = obj.encoding.name
        entry["value"] = obj if obj.ascii_only? || (obj.encoding == Encoding::UTF_8 && obj.valid_encoding?)
      when Array
        entry["type"] = "ARRAY"
        entry["length"] = obj.length
      when Hash
        entry["type"] = "HASH"
        entry["size"] = obj.size
      when Class then entry["type"] = "CLASS"
      when Module then entry["type"] = "MODULE"
      when Regexp then entry["type"] = "REGEXP"
      when Float, Integer, true, false, nil then return JSON.generate(obj) + "\n"
      else entry["type"] = "OBJECT"
      end
      if file = allocation_sourcefile(obj)
        entry["file"] = file
        entry["line"] = allocation_sourceline(obj)
        entry["generation"] = allocation_generation(obj)
      end
      JSON.generate(entry) + "\n"
    end
  end
end
