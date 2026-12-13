use spec
use ../lib/union_circuit

# Independently check that a wire can be produced in one gate.
-> has_union_pair(available, size, word)
  i = 0
  while i < size
    j = i+1
    while j < size
      return true if (available[i] | available[j]) == word
      j += 1
    i += 1
  false

describe "All-but-one union circuits" ->
  it "builds each internal wire and output from a pair of earlier wires" ->
    [5,6,7,8,9,11,16].each -> (width)
      inputs = i64[width]
      outputs = i64[width]
      words = i64[3*width]
      available = i64[4*width]
      i = 0
      while i < width
        inputs[i] = 1<<i
        available[i] = inputs[i]
        i += 1
      n = wassat_union_tree(inputs,outputs,words,0,width)
      expect(n > 0).to eq(true)
      i = n
      while i > 0
        i -= 1
        expect(words[i] > words[i+1]).to eq(true)
        expect(has_union_pair(available,width+n-i-1,words[i])).to eq(true)
        available[width+n-i-1] = words[i]
      i = 0
      while i < width
        expect(outputs[i]).to eq(((1<<width)-1) ^ inputs[i])
        expect(has_union_pair(available,width+n,outputs[i])).to eq(true)
        i += 1
      expect(wassat_union_tree(inputs,outputs,i64[n-1],0,width)).to eq(-1)

spec_summary
