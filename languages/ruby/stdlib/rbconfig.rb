# Native extension build settings for the guest. Keep the original make
# variables apart from the expanded strings applications can mutate.
CROSS_COMPILING = nil unless defined?(CROSS_COMPILING)

module RbConfig
  prefix = CONFIG.fetch("prefix")
  include_dir = File.expand_path("../include", __dir__)
  bundle = CONFIG.fetch("DLEXT") == "bundle"
  cc = ENV.fetch("CC", "cc")
  shared = bundle ? "-bundle" : "-shared"
  bridge = File.join(include_dir, "tungsten_ruby.c")
  arch = RUBY_PLATFORM
  CONFIG.update(
    "arch" => arch.dup,
    "ruby_version" => RUBY_VERSION.sub(/\d+\z/, "0"),
    "rubylibprefix" => File.join(CONFIG["libdir"], "ruby"),
    "topdir" => CONFIG["archdir"].dup,
    "ruby_install_name" => CONFIG["RUBY_INSTALL_NAME"].dup,
    "RUBY_SO_NAME" => +"tungsten-ruby",
    "LIBRUBY_A" => +"libtungsten-ruby.a",
    "rubyhdrdir" => include_dir,
    "rubyarchhdrdir" => include_dir.dup,
    "CC" => cc.dup,
    "OUTFLAG" => +"-o ", "COUTFLAG" => +"-o ", "CSRCFLAG" => +"",
    "CCDLFLAGS" => +"-fPIC", "LIBPATHFLAG" => +" -L%s", "RPATHFLAG" => +"",
    "LDSHARED" => +"#{cc} #{shared} -fPIC \"#{bridge}\"",
    "LDSHAREDXX" => +"#{ENV.fetch("CXX", "c++")} #{shared} -fPIC \"#{bridge}\"",
    "DLEXT2" => +"",
    "NULLCMD" => +":", "RM" => +"rm -f", "MAKEDIRS" => +"mkdir -p", "EXEEXT" => +"",
    "PATH_SEPARATOR" => File::PATH_SEPARATOR.dup, "SHELL" => +"/bin/sh",
    "INSTALL" => +"install -c", "CP" => +"cp", "RANLIB" => +"ranlib",
    "CXX" => ENV.fetch("CXX", "c++").dup,
    "OBJEXT" => +"o", "LIBEXT" => +"a"
  )
  %w[site vendor].each do |group|
    lib = File.join(CONFIG["libdir"], "ruby", group + "_ruby")
    CONFIG[group + "dir"] = lib
    CONFIG[group + "libdir"] ||= lib.dup
    CONFIG[group + "archdir"] = File.join(lib, arch)
    CONFIG[group + "hdrdir"] = File.join(include_dir, group)
  end
  %w[configure_args CFLAGS CXXFLAGS ARCH_FLAG CPPFLAGS LDFLAGS DLDFLAGS LIBS DLDLIBS LIBRUBYARG LIBRUBYARG_STATIC LIBRUBYARG_SHARED].each do |name|
    CONFIG[name] = +""
  end
  MAKEFILE_CONFIG = CONFIG.transform_values(&:dup)

  def self.ruby
    File.join(CONFIG["bindir"], CONFIG["ruby_install_name"] + CONFIG["EXEEXT"])
  end

  def self.expand(value, config = CONFIG, active = {})
    expanded = value.gsub(/\$\$|\$\(([^()]*)\)|\$\{([^{}]*)\}/) do |token|
      next "$" if token == "$$"
      key, substitution = token[2...-1].split(":", 2)
      next token if active[key] || !config[key]
      replacement = expand(config[key].dup, config, active.merge(key => true))
      if substitution
        suffix, to = substitution.split("=", 2)
        replacement = replacement.gsub(/#{Regexp.escape(suffix)}(?=\s|\z)/, to) if to
      end
      replacement
    end
    value.replace(expanded) if expanded != value
    value
  end
end
