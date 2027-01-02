# What an executable links beyond the shared driver. Each entry point sets
# `compiler_image` before it loads tungsten_driver, so the driver never names a
# class that only another image has. This is the default image, which links
# neither the GPU emitter nor the interpreter; the driver hands a program that
# needs one of them to the image that does (delegate_compiler_image).

use compiler_gpu_emitter

+ CompilerImage
  # An optional backend image can consume packed WIRE before serialization.
  -> wire_module_backend(names, path)
    nil

  -> emit_wire_object(mod, kinds, names, path)
    false

  -> gpu_emitter
    CompilerGPUEmitter.new()

  -> interpreter(args)
    raise "this compiler image does not link the interpreter"

  -> start_repl(jit_mode, hot_mode)
    raise "this compiler image does not link the REPL"
