# PairCover

Use `tungsten-arithmetic-geometry/pair_cover`. For an incidence
matrix of sets on a finite universe, `PairCover.find(rows,cols,words,head,link)`
returns `a*cols+b` if two columns cover every row, or -1
if impossible. A repeated column is allowed. To require
one column of each of two types, append two rows marking
the types.

Supply positive dimensions up to one million, packed columns
of `ceil(rows/30)` signed 64-bit words each, low bit first.
Only low 30 bits are used per word. Scratch vectors `head`
and `link` must contain at least `2^min(rows,12)` and `cols`
entries respectively. Buffers must be distinct. The method
overwrites both scratch arrays and preserves the input.
Memory for the supplied buffers is the caller's responsibility.

Every solution has an ordering whose first column covers
row zero. For that column with prefix mask A, the second
column may omit any subset of A in the prefix and nothing
else. Group the second columns by prefix, enumerate these
omissions by submask descent, then test candidate pairs
on every word. This is exact even for a partial final word.
Worst-case work is quadratic in the number of columns
times the word count, plus construction of the buckets.
