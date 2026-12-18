# frozen_string_literal: true

module FileUtils
  def self.copy_stream(source, destination)
    IO.copy_stream(source, destination)
  end

  def self.remove_entry(path, force = false)
    if File.lstat(path).directory?
      Dir.children(path).each do |entry|
        remove_entry(File.join(path, entry), force)
      end
      Dir.rmdir(path)
    else
      File.unlink(path)
    end
    nil
  rescue SystemCallError
    raise unless force
  end

  def self.rm_rf(paths)
    Array(paths).each { |path| remove_entry(path, true) }
  end

  def self.rm_f(paths)
    Array(paths).each do |path|
      begin
        File.unlink(path)
      rescue SystemCallError
      end
    end
  end

  def self.mkdir_p(paths, mode: 0777)
    Array(paths).each do |path|
      next if File.directory?(path)
      parent = File.dirname(path)
      mkdir_p(parent, mode: mode) if parent != path
      begin
        Dir.mkdir(path, mode)
      rescue Errno::EEXIST
        raise unless File.directory?(path)
      end
    end
  end
end
