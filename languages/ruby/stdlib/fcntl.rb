# frozen_string_literal: true

module Fcntl
  F_GETFD = 1
  F_SETFD = 2
  F_GETFL = 3
  F_SETFL = 4
  FD_CLOEXEC = 1
  O_RDONLY = File::RDONLY
  O_RDWR = File::RDWR
  O_WRONLY = File::WRONLY
  O_CREAT = File::CREAT
  O_TRUNC = File::TRUNC
  O_EXCL = File::EXCL
  O_NONBLOCK = File::NONBLOCK
  O_APPEND = File::APPEND
end
