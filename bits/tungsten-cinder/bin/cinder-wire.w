# Optional combined image. The regular bootstrap compiler has no dependency
# on the backend and can still build Cinder from scratch.
use ../../../compiler/lib/driver_modules
use ../lib/cinder

+ CinderCompilerImage < CompilerImage
  -> wire_module_backend(names, path)
    return nil if names.size() != 1 || names[0] != "@module"
    if path == nil || cinder_host_os() != "macos" || cinder_default_target().index("arm64") == nil
      raise "expected a module object on macOS arm64"
    self

  # Use one symbol namespace for the entire unit. In particular a native
  # main needs registration, string tables and initializers from emit_artifact.
  -> wire_module_bytes(mod, frames)
    cfg = CinderOptConfig.new(3)
    cfg.debug = false
    cfg.frame_pointers = frames
    init = 0
    abi = 0
    mod[:functions].each ->(f)
      if f[:name] == "main"
        init += 1
      elsif f[:raw_i64_signature] != true || f[:raw_return_type] != :i64 || f[:export_symbol] != nil || f[:embedded_ll] != nil
        abi += 1
    if init == 0 && abi == 0 && !frames && mod[:strings].empty?()
      direct = cinder_compile_wire_batch_a64(mod[:functions], wire_kind_symbols, cfg)
      return direct.build_bytes() if direct != nil
    ccall("w_eputs", "Cinder WIRE module fallback: entry=[init] ABI=[abi] functions=" + mod[:functions].size().to_s())
    cinder_compile_ll_a64(emit_artifact(mod, frames), true, cfg).build_bytes()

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
