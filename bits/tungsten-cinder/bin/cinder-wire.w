# Optional combined image. The regular bootstrap compiler has no dependency
# on the backend and can still build Cinder from scratch.
use ../../../compiler/lib/driver_modules
use ../lib/cinder

+ CinderCompilerImage < CompilerImage
  -> emit_wire_object(mod, kinds, names, path)
    return false if names.empty?()
    if path == nil || cinder_host_os() != "macos" || cinder_default_target().index("arm64") == nil
      raise "expected WIRE symbols and an output object on macOS arm64"
    requested = {}
    names.each ->(symbol)
      raise "duplicate WIRE function [symbol]" if requested[symbol] != nil
      requested[symbol] = false
    mod[:functions].each ->(f)
      symbol = f[:name]
      next if requested[symbol] == nil
      raise "ambiguous WIRE function [symbol]" if requested[symbol] != false
      requested[symbol] = f
    batch = []
    names.each ->(symbol)
      raise "unknown WIRE function [symbol]" if requested[symbol] == false
      batch.push(wire_prepare_object_function(requested[symbol]))
    cfg = CinderOptConfig.new(3)
    cfg.debug = false
    writer = cinder_compile_wire_batch_a64(batch, kinds, cfg)
    raise "unsupported WIRE function in [names]" if writer == nil
    raise "cannot write [path]" if !writer.build_bytes().write_file(path)
    true

compiler_image = CinderCompilerImage.new()
use ../../../compiler/tungsten_driver
ccall("w_compiler_image_lean_profile")
