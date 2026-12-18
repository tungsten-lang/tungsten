# Build native libraries against Tungsten's headers and callback adapter.
require "fileutils"
require "shellwords"

module RubyExtensions
  def self.build(dir, sources = Dir.glob(File.join(__dir__, "ext", "*.c")))
    FileUtils.mkdir_p(dir)
    darwin = RUBY_PLATFORM.include?("darwin")
    cc = Shellwords.split(ENV.fetch("CC", "cc"))
    include_dir = File.join(__dir__, "include")
    sources.each do |source|
      name = File.basename(source, ".c")
      library = File.join(dir, name + (darwin ? ".bundle" : ".so"))
      system(*cc, "-fPIC", "-pthread", darwin ? "-bundle" : "-shared", "-I", include_dir,
             File.join(include_dir, "tungsten_ruby.c"), source, "-o", library, exception: true)
    end
  end
end

RubyExtensions.build(ARGV.fetch(0)) if $PROGRAM_NAME == __FILE__
