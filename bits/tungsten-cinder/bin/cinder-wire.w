# Optional combined image. The regular bootstrap compiler has no dependency
# on the backend and can still build Cinder from scratch.
use ../../../compiler/lib/driver_modules
use ../lib/cinder

+ CinderCompilerImage < CompilerImage
  -> emit_wire_object(mod, kinds, names, path)
    return false if names.empty?()
    if names.size() != 1 || path == nil || cinder_host_os() != "macos" || cinder_default_target().index("arm64") == nil
      raise "expected one WIRE symbol and an output object on macOS arm64"
    symbol = names[0]
    selected = nil
    mod[:functions].each ->(f)
      if f[:name] == symbol
        raise "ambiguous WIRE function [symbol]" if selected != nil
        selected = f
    raise "unknown WIRE function [symbol]" if selected == nil
    wire_prepare_object_function(selected)
    cfg = CinderOptConfig.new(3)
    cfg.debug = false
    writer = cinder_compile_wire_leaf_a64(selected, kinds, cfg)
    raise "unsupported WIRE function [symbol]" if writer == nil
    raise "cannot write [path]" if !writer.build_bytes().write_file(path)
    true

compiler_image = CinderCompilerImage.new()
use ../../../compiler/tungsten_driver
ccall("w_compiler_image_lean_profile")
