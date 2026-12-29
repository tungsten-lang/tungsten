# OS — deprecated operating-system interface. See System, File and Dir.
# Keep the original nil-on-failure reads and existence test for directories.

@deprecated "Use capture() or system() for commands, File and Dir for files, and System.platform or System.arch for the target."
+ OS
  # Explicit runtime names avoid recursively calling these same-named methods.
  -> .capture(cmd)
    ccall("__w_capture", cmd)

  -> .system(cmd)
    ccall("__w_system", cmd)

  -> .directory?(path)
    file_directory?(path)

  -> .exists?(path)
    file_exists?(path)

  -> .file?(path)
    file_exists?(path)

  -> .file_mtime_ns(path)
    ccall("__w_file_mtime_ns", path)

  -> .file_size(path)
    ccall("__w_file_size", path)

  -> .read_file(path)
    ccall("__w_read_file", path)

  -> .read_file_bytes(path)
    ccall("__w_read_file_bytes", path)

  -> .read_dir(path)
    ccall("__w_file_read_dir", path)

  -> .write_file(path, data)
    ccall("__w_write_file", path, data)

  -> .platform
    System.platform

  -> .arch
    System.arch
