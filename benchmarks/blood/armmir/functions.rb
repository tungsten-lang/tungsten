# frozen_string_literal: true

# Experiment on the compiler's own LLVM output. Retain each function once
# and send a new module manifest on every edit. Cinder still sees a complete
# module and recomputes IPA, inlining, code generation and relocations.
require "csv"
require "digest"
require "json"
require "open3"
require "fileutils"

def digest(bytes)
  Digest::SHA256.hexdigest(bytes)
end

def checked_read(path, hash)
  bytes = File.binread(path)
  raise "corrupt entry" unless digest(bytes) == hash

  bytes
end

def pack_module(src, db, context)
  index = []
  copied = bytes = 0
  prelude = +"".b
  cursor = 0
  names = {}
  # This deliberately accepts only the emitter's single-line headers.
  src.scan(/^define [^\n]*?@([^ (]+)\(.*?^\}\n/m) do |(name)|
    span = Regexp.last_match
    raise "duplicate symbol" if names[name]

    names[name] = true
    prelude << src.byteslice(cursor...span.begin(0))
    body = span[0]
    hash = digest(body)
    path = File.join(db, hash)
    if File.exist?(path)
      copied += 1
    else
      File.binwrite(path, body)
      bytes += body.bytesize
    end
    index << [name, prelude.bytesize, hash]
    cursor = span.end(0)
  end
  prelude << src.byteslice(cursor..)
  raise "missed definition" if prelude.match?(/^define /) || index.empty?

  # The complete non-function bytes include target layouts, aliases,
  # registration tables, slab contents, declarations and attributes.
  # No blob alone is a valid unit of executable code.
  key = digest(prelude)
  File.binwrite(File.join(db, key), prelude)
  manifest = JSON.generate("context" => context, "module" => key, "functions" => index)
  [manifest, copied, bytes, prelude.bytesize]
end

def unpack_module(manifest, db, current)
  index = JSON.parse(manifest)
  raise ArgumentError, "stale context" unless index.fetch("context") == current

  key = index.fetch("module")
  prelude = checked_read(File.join(db, key), key)
  cursor = 0
  out = +"".b
  index.fetch("functions").each do |name, offset, hash|
    raise "invalid span" unless offset.between?(cursor, prelude.bytesize)

    out << prelude.byteslice(cursor...offset)
    body = checked_read(File.join(db, hash), hash)
    raise "wrong definition" unless body.lines.first.include?("@#{name}(")

    out << body
    cursor = offset
  end
  out << prelude.byteslice(cursor..)
end

root = File.expand_path("../../..", __dir__)
Dir.chdir(root)
work = File.expand_path(ARGV.fetch(0))
db = File.join(work, "functions")
Dir.mkdir(db)
exe = "bits/tungsten-cinder/bin/cinder"
flags = %w[compile -mcpu=native -O3 --no-debug -c]
source_keys = %w[bin/tungsten-compiler runtime/runtime.h] + [exe] + Dir.glob("core/**/*.w").sort
context = { "version" => 1, "compiler_core_abi" => digest(source_keys.map { |k| k + Digest::SHA256.file(k).hexdigest }.join),
            "target" => `uname -mr`.strip, "cpu" => `sysctl -n machdep.cpu.brand_string`.strip, "flags" => flags }
puts CSV.generate_line(%w[phase functions hits new_body_bytes module_bytes index_bytes pack_ms unpack_ms ir_sha256 object_sha256])
%w[cold edit repeat].each do |phase|
  src = File.binread(File.join(work, "#{phase}.ll"))
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  manifest, hits, bytes, module_size = pack_module(src, db, context)
  packed = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  path = File.join(work, "#{phase}.json")
  File.write(path, manifest)
  output = unpack_module(File.read(path), db, context)
  finish = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  raise "IR mismatch" unless src == output
  context.each_key do |key|
    begin
      unpack_module(manifest, db, context.merge(key => "changed"))
      raise "unsafe reuse"
    rescue ArgumentError => error
      raise unless error.message == "stale context"
    end
  end

  hashes = [phase, "#{phase}-replay"].map do |name|
    input = File.join(work, "#{name}.ll")
    File.binwrite(input, output) if name != phase
    obj = File.join(work, "#{name}.o")
    log, status = Open3.capture2e({ "TUNGSTEN_ROOT" => root, "TUNGSTEN_SHARD_CACHE" => "0" }, exe, *flags, input, "-o", obj)
    raise log unless status.success?

    Digest::SHA256.file(obj).hexdigest
  end
  raise "object mismatch" unless hashes.uniq.one?

  puts CSV.generate_line([phase, JSON.parse(manifest)["functions"].size, hits, bytes, module_size, manifest.bytesize,
                          ((packed - start) * 1000).round(1), ((finish - packed) * 1000).round(1), digest(src), hashes.first])
end
