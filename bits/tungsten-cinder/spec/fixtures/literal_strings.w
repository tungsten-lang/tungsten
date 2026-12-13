# Cover both direct copies and growth, including room for the final
# NUL. Check the bytes and character count after a non-ASCII append.
-> build_text(capacity)
  buf = StringBuffer(capacity)
  buf << "prefix"
  buf << "12345678"
  buf << "abcdefg"
  buf << "0123456789abcde"
  buf << "0123456789abcdef"
  buf << "abcdefghijklmnopq"
  buf << "éclair!"
  buf << "abcdefghijklmnopqrstuvwxyz0123456789"
  << buf.byte_size()
  text = buf.to_s
  << text.size()
  << text[70]
  << text

build_text(16)
build_text(21)
build_text(22)
build_text(128)
seed = "abcdef"
repeated = seed.repeat(31)
<< repeated.count("fab")
<< "ab".repeat(15).count("aba")
<< "éî".repeat(7).count("îé")
