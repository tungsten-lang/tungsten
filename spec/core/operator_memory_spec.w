# An operator leaves no memory behind, in compiled code or in the interpreter.
# The interpreter once allocated two cells for each: 80 MB in this loop.
start = Process.memory_footprint
i = 0
odd = 0
while i < 300000
  odd += 1 if i % 2 == 1
  i = i + 1
grown = Process.memory_footprint - start
if odd != 150000 || grown > 16000000
  << "FAIL counted [odd], [grown] bytes more"
  exit 1
<< "PASS operators leave no memory behind"
