# frozen_string_literal: true

require "fileutils"

class Dir
  def self.tmpdir
    [ENV["TMPDIR"], ENV["TMP"], ENV["TEMP"], "/tmp", "."].each do |dir|
      next if !dir || dir.empty?
      next unless File.directory?(dir) && File.writable?(dir)
      next if File.world_writable?(dir) && !File.sticky?(dir)
      return File.expand_path(dir)
    end
    raise ArgumentError, "could not find a temporary directory"
  end

  module Tmpname
    def self.create(basename, directory)
      parts = basename.is_a?(Array) ? basename : [basename]
      prefix = parts[0]
      suffix = parts[1]
      raise ArgumentError, "unexpected prefix: #{prefix.inspect}" unless prefix.is_a?(String)
      if suffix && !suffix.is_a?(String)
        raise ArgumentError, "unexpected suffix: #{suffix.inspect}"
      end
      prefix = prefix.delete("/")
      suffix = suffix.to_s.delete("/")
      directory ||= Dir.tmpdir
      tries = 0
      begin
        id = Random.rand(1 << 80).to_s(36)
        path = File.join(directory, "#{prefix}#{Process.pid}-#{id}#{suffix}")
        yield path
      rescue Errno::EEXIST
        tries += 1
        retry if tries < 128
        raise
      end
    end
  end

  def self.mktmpdir(basename = "d", directory = nil)
    path = Tmpname.create(basename, directory) do |candidate|
      Dir.mkdir(candidate, 0700)
      candidate
    end
    return path unless block_given?
    begin
      yield path.dup
    ensure
      FileUtils.remove_entry(path)
    end
  end
end
