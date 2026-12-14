# Small GPT-2 vocabulary. No checkpoint or GPU required.
use tungsten-llama/tokenizer

-> check_vocab(tokens)
  src = Tungsten:Llama:TokenizerSource.new({
    "tokenizer.ggml.tokens": tokens,
    "tokenizer.ggml.merges": []
  })
  tok = Tungsten:Llama:Tokenizer.new(src)
  text = "a é\n"
  ids = tok.encode(text)
  if ids.size != 5 then raise "unexpected encoded length"
  i = 0
  while i < 5
    if ids[i] != i then raise "unexpected byte token at [i]"
    i += 1
  if tok.decode(ids) != text then raise "UTF-8 round trip failed"

# The UTF-8 bytes of é are C3 A9, which map to Ã and ©.
plain = ["a", "Ġ", "Ã", "©", "Ċ"]
check_vocab(plain)
wrapped = []
plain.each ->(piece)
  s = StringBuffer(4)
  i = 0
  while i < piece.size
    b = piece.byte_at(i)
    s << Codepoint.new(b).to_s
    i += 1
  wrapped.push(s.to_s)
check_vocab(wrapped)
<< "tokenizer round trips passed"
