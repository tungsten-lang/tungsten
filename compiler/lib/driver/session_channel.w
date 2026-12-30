# Private, inherited Unix stream pair for the macOS arm64 object runner.
# Only the first endpoint needs SO_NOSIGPIPE. A failed request must never
# crash the compiler, or be retried after user code could have executed.
fn session_pair(dummy) (i64) i64
  ll <<~IR
    entry:
      %pair = alloca i64, align 8
      %one = alloca i32, align 4
      store i32 1, ptr %one
      %rc = call i32 @socketpair(i32 1, i32 1, i32 0, ptr %pair)
      %ok = icmp eq i32 %rc, 0
      br i1 %ok, label %configure, label %failed
    configure:
      %fds = load i64, ptr %pair
      %fd = trunc i64 %fds to i32
      %set = call i32 @setsockopt(i32 %fd, i32 65535, i32 4130, ptr %one, i32 4)
      %ready = icmp eq i32 %set, 0
      br i1 %ready, label %done, label %cleanup
    done:
      ret i64 %fds
    cleanup:
      %high = lshr i64 %fds, 32
      %other = trunc i64 %high to i32
      call i32 @close(i32 %other)
      call i32 @close(i32 %fd)
      br label %failed
    failed:
      ret i64 -1
  IR

fn session_close(fd) (i64) i64
  ll <<~IR
    entry:
      %f = trunc i64 %fd to i32
      call i32 @close(i32 %f)
      ret i64 0
  IR

fn session_invoke(fd) (i64) i64
  ll <<~IR
    entry:
      %f = trunc i64 %fd to i32
      %buf = alloca i32, align 4
      store i32 1, ptr %buf
      %sent = call i64 @write(i32 %f, ptr %buf, i64 1)
      %ok = icmp eq i64 %sent, 1
      br i1 %ok, label %wait, label %failed
    wait:
      %n = call i64 @read(i32 %f, ptr %buf, i64 4)
      %full = icmp eq i64 %n, 4
      br i1 %full, label %done, label %failed
    done:
      %code = load i32, ptr %buf
      %raw = zext i32 %code to i64
      ret i64 %raw
    failed:
      ret i64 -1
  IR

-> session_stop
  if native_session[:server] != nil
    session_close(native_session[:server])
    native_session[:server] = nil
  if native_session[:client] != nil
    session_close(native_session[:client])
    native_session[:client] = nil
  if native_session[:runner] != nil
    native_session[:runner].wait()
    native_session[:runner] = nil
  native_session[:ready] = false
  nil

-> session_start
  native_session[:runner] = Process.spawn(["/bin/sh", "-c", "exec \"$1\" </dev/null", "session", native_session[:binary]])
  session_close(native_session[:server])
  native_session[:server] = nil
  nil

-> session_execute
  if native_session[:runner] == nil
    status = ccall("w_run_argv", ["/bin/sh", "-c", "exec \"$1\" </dev/null", "session", native_session[:binary]])
    if status >= 256
      return 128 + (status - 256)
    return status < 0 ? 1 : status
  native_session[:mode] += " runner=" + native_session[:runner].pid.to_s()
  raw = session_invoke(native_session[:client]) ## i64
  if raw < 0
    session_stop()
    raise "native session runner lost before confirmation"
  signal = raw & 127
  status = signal == 0 ? ((raw >> 8) & 255) : (128 + signal)
  if status == 125
    session_stop()
    native_session[:disabled] = true
  status
