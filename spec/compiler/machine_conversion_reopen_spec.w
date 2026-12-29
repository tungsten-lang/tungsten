# spec: compiled -- a non-Core conversion must keep its method call
+ Int
  -> to_f
    ~99.0
  -> to_s
    "custom"

-> converted(x, y) (i64 i64)
  text = (x + y).to_s()
  [text.size(), text.byte_at(0), (x + y).to_f()]

raise "overridden conversion" if converted(5, 4) != [6, 99, ~99.0]

-> append_reopened(x, y) (i64 i64)
  sink = StringBuffer(1)
  text = (x + y).to_s()
  sink << text
  sink.to_s()

raise "overridden buffer conversion" if append_reopened(5, 4) != "custom"
<< "conversion overrides OK"
