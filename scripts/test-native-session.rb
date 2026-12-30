# frozen_string_literal: true

# The protocol is synchronous. Verify actual status and output, the host
# inode and runner PID, and the full-rebuild boundary on unsupported changes.
require "open3"
require "tmpdir"
require "timeout"

ROOT = File.expand_path("..", __dir__)
COMPILER = ENV.fetch("TUNGSTEN", "#{ROOT}/bin/tungsten-compiler")
OBJECTS = RUBY_PLATFORM.match?(/arm64-darwin/) && File.executable?("#{ROOT}/bits/tungsten-cinder/bin/cinder")

def session(*flags)
  Open3.popen2e(COMPILER, "run", "--release", "--session", *flags, "test.w") do |input, output, wait|
    ready = output.gets
    raise ready.inspect unless ready == "session ready\n"

    request = lambda do |command, status, mode, text|
      input.puts(command)
      log = +""
      line = Timeout.timeout(180) do
        loop do
          line = output.gets or raise "compiler exited after #{command}: #{log}"
          break line if line.start_with?("session done ")
          log << line
        end
      end
      unless line.start_with?("session done #{status} ") && line.match?(mode) && log.match?(text)
        raise "for #{command} wanted #{status} #{mode.inspect}, #{text.inspect}, got #{line}#{log}"
      end
      puts line.strip
      line[/runner=(\d+)/, 1]
    end
    yield request
  ensure
    input.puts("quit") if wait.alive?
    input.close
    raise "compiler failed" unless wait.value.success? || $!
  end
  raise "leaked private host" unless Dir["tungsten-session.*"].empty?
end

def leaf(body, factor = 7)
  File.write("points.w", <<~W)
    -> adjust(x) (i64) i64
      #{body}

    -> extra(x, y) (i64 i64) i64
      x * #{factor} + y
  W
end

def verify_plain
  out, err, status = Open3.capture3(COMPILER, "run", "--release", "test.w")
  raise [out, err, status].inspect unless status.success? && out == "51\n"
end

Dir.mktmpdir("native-session-") do |work|
  ENV.update("TUNGSTEN_ROOT" => ROOT, "TMPDIR" => work, "BIT_HOME" => "#{work}/bits",
             "TUNGSTEN_CACHE_DIR" => ENV.fetch("SESSION_TEST_CACHE", "#{work}/cache"),
             "TUNGSTEN_UNIT_NAMES" => "#{work}/units", "TUNGSTEN_SESSION_OBJECTS" => "1")
  Dir.chdir(work) do
    File.write("units", File.read("#{ROOT}/data/unit_names.txt"))
    File.write("mid.w", "use points\n-> score(x) (i64) i64\n  adjust(x) * 2\n")
    File.write("test.w", <<~W)
      use mid
      n = read_file("oracle").to_i() ## i64
      exit(23) if score(7) != n
      exit(17) if extra(7, 2) != 51
      << extra(7, 2)
    W
    File.write("oracle", "242")
    leaf("x * 3 + 100")
    check = "check mid.w"
    _, err, status = Open3.capture3(COMPILER, "run", "--session", "test.w")
    raise err if status.success? || !err.include?("--release")

    # Reserve enough room for deliberate full refreshes in this sequence.
    session("--batch-worker-memory-mb", "4096") do |request|
      runner = request.call("run", 0, /link/, /^51$/)
      host = Dir["tungsten-session.*/host"].fetch(0)
      stamp = File.stat(host)
      raise "missing persistent native runner" if OBJECTS && !runner
      request.call(check, 0, /check-full/, /^200 OK$/)
      request.call(check, 0, /check-hit/, /^200 OK$/)
      File.write("oracle", "0")
      request.call("run", 23, /reuse/, /\A\z/)
      File.write("oracle", "244")
      mtime = File.mtime("points.w")
      leaf("x * 3 + 101")
      File.utime(mtime, mtime, "points.w")
      request.call(check, 0, /check-edit leaves=1/, /^200 OK$/)
      patch = OBJECTS ? /patch objects=1/ : /link/
      pid = request.call("run", 0, patch, /^51$/)
      if OBJECTS
        raise "replaced host" unless pid == runner && File.stat(host).ino == stamp.ino && File.mtime(host) == stamp.mtime
      end
      leaf("x + x + x + 101", 6)
      request.call("run", 17, OBJECTS ? /patch objects=2/ : /link/, /\A\z/)
      request.call("run", 17, /reuse/, /\A\z/)
      leaf("x + x + x + 101")
      request.call("run", 0, patch, /^51$/)
      # Ordinary calls run all guards, regardless of what passed in a session.
      verify_plain
      if OBJECTS
        File.write(Dir["tungsten-session.*/leaf0.o"].fetch(0), "corrupt")
        replacement = request.call("run", 0, /link core=memory/, /^51$/)
        raise "stale runner" if replacement == runner
      end
      File.write("mid.w", File.read("mid.w").sub("* 2", "* 3"))
      request.call("run", 23, /link/, /\A\z/)
      File.write("mid.w", File.read("mid.w").sub("* 3", "* 2"))
      leaf("x + 115")
      request.call("run", 0, /link/, /^51$/)
      File.write("points.w", File.read("points.w").sub("adjust(x) (i64)", "adjust(x, y) (i64 i64)"))
      request.call(check, 1, /check-full/, /adjust/)
      request.call("run", 1, /error/, /adjust/)
      leaf("x + 115")
      File.rename("points.w", "backup")
      request.call(check, 1, /check-full/, /points/)
      File.rename("backup", "points.w")
      request.call("run", 0, /link/, /^51$/)
      leaf("x +")
      request.call("run", 1, /error/, /points/)
      leaf("x + 115")
      request.call("run", 0, /link/, /^51$/)
      # An expression that reads external input is ineligible, even with
      # exactly the same signature and the same initial answer.
      File.write("offset", "115")
      leaf('x + (read_file("offset").to_i() ## i64)')
      request.call("run", 0, /link/, /^51$/)
      File.write("offset", "116")
      request.call("run", 23, /reuse/, /\A\z/)
      File.write("offset", "115")
      request.call("run", 0, /reuse/, /^51$/)
      File.open("units", "a") { |f| f.puts "sessionUnit" }
      request.call("run", 1, /error/, /toolchain changed/)
    end

    if OBJECTS
      session("--batch-worker-memory-mb", "1") do |request|
        runner = request.call("run", 0, /slots=1.*renew/, /^51$/)
        request.call(check, 0, /check-full.*renew/, /^200 OK$/)
        File.write("points.w", File.read("points.w").sub("x * 7 + y", "x * 6 + y"))
        request.call(check, 0, /check-edit leaves=1.*renew/, /^200 OK$/)
        pid = request.call("run", 17, /patch objects=1.*renew/, /\A\z/)
        raise "lost host across compiler renewal" unless runner && pid == runner
        File.write("points.w", File.read("points.w").sub("x * 6 + y", "x * 7 + y"))
        request.call("run", 0, /patch objects=1.*renew/, /^51$/)
      end
    end
    ENV["TUNGSTEN_SESSION_OBJECTS"] = "0"
    session("--batch-worker-memory-mb", "1") do |request|
      request.call(check, 0, /renew/, /^200 OK$/)
      request.call(check, 0, /check-full.*renew/, /^200 OK$/)
      request.call("run", 0, /slots=0.*renew/, /^51$/)
    end
  end
end
puts "native session checks passed"
