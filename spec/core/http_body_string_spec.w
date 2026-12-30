# spec: compiled -- exercises the native networking runtime and collector
# HTTP readers own their chunks through assembly. The result must stand
# alone even when the view parent is reused or the chunks are collected.
-> assembled(parts)
  ccall("w_http_body_string", parts)

-> rejection(parts)
  begin
    assembled(parts)
  rescue error
    return true
  false

GC.enable
empty = ByteArray.new(0)
raise "empty body" if assembled([]) != "" || assembled([empty, empty]) != ""
buf = ByteArray.new(260)
i = 0
while i < 256
  buf[i + 2] = i
  i += 1
raise "short body" if assembled([buf[67...69], empty, buf[69...72]]) != "ABCDE"
raise "single view" if assembled([buf[67...75]]) != "ABCDEFGH"
parts = [empty, buf[2...100], buf[100...258], empty]
s = assembled(parts[1...3])
buf[2] = 42
buf[257] = 42
parts = nil
buf = nil
GC.major
GC.wait_sweep
raise "binary length" if s.size != 256
i = 0
while i < 256
  raise "binary byte" if s.byte_at(i) != i
  i += 1
raise "byte type" if !rejection([empty, "text"])
raise "array type" if !rejection("text")
<< "PASS HTTP body strings"
