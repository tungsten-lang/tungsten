require "native_probe"
raise "loaded twice" if require("native_probe")

events = []
begin
  NativeProbe.yield_with_cleanup(events) do |log|
    log << :body
    raise ArgumentError, "guest error"
  end
  raise "lost exception"
rescue ArgumentError => error
  raise unless error.message == "guest error"
end
raise "missed cleanup" unless events == [:body, :ensure]

IO.pipe do |reader, writer|
  thread = NativeProbe.spawn(-> { writer.write("X") })
  raise "wrong byte" unless NativeProbe.receive(reader) == 88
  raise "wrong thread result" unless thread.value == 1
end
puts "Native extension checks passed"
