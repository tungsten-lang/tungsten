# Exact sequence search

Tungsten's `PatternSearch` and `AhoCorasick` classes work on strings and indexed arrays. They search strings as UTF-8 **bytes**. For ASCII text, each byte offset is also a character offset. You can mix single-quoted ASCII literals, double-quoted strings and strings built at runtime. Arrays, including typed arrays, use element offsets.

```tungsten
PatternSearch.kmp_index('ababa', "ba")             # 1
PatternSearch.boyer_moore_index("éabc", 'abc')    # 2
PatternSearch.overlap_lengths('ababa', 'aba')     # [3, 1]
AhoCorasick.new(['aba', 'ba']).matches('aba')     # [[0, 0], [1, 1]]

PatternSearch.boyer_moore_index([1, 2, 3], [2, 3]) # 1
PatternSearch.overlap_lengths([1, 2, 1], [1, 2])  # [1]

index = AhoCorasick.new([[3, 4, 5], [4, 5], [7]])
index.matches([1, 3, 4, 5])                       # [[1, 0], [2, 1]]
index.longest_overlaps([1, 3, 4])               # [[0, 2], [1, 1]]
```

Single quotes preserve backslashes literally. For example, `'\n'` matches two bytes and `"\n"` matches a newline. For an embedded NUL, use `"\0"` or `"\u0000"`. The [ASCII spec](../spec/core/pattern_search_ascii_spec.w) checks every byte from 0 through 127.

`kmp_index` and `boyer_moore_index` return the first offset, `nil` when absent, and zero for an empty pattern. `overlap_lengths` returns every positive length at which the end of the first sequence equals the start of the second, longest first. KMP uses a prefix table, so it takes linear time in the two sequence lengths. Boyer–Moore prepares bad-character and strong good-suffix shifts in linear time and can skip portions of a large text. Exact comparisons remain necessary.

`AhoCorasick.new(patterns)` builds a reusable trie and failure links. `matches(text)` returns `[start_offset, pattern_id]` records, including overlapping matches. Empty patterns match at every boundary. Duplicate patterns retain distinct IDs. `longest_overlaps(text)` returns one `[pattern_id, length]` record for each pattern with a nonempty head matching the text's tail. The index stores each prefix's pattern IDs, so a single scan finds candidate overlaps against all supplied patterns. Building the index and scanning the text are linear apart from stored and reported matches. Large numbers of shared prefixes or reported matches can use substantial memory.

For DETOUR traveler histories, use vertex-ID arrays. A matching tail and head supplies a path-overlap candidate. It does not establish that the travelers have equal costs, coverage, or remaining obligations. DETOUR's exact state comparison remains responsible for merging.

The implementation is in [`core/pattern_search.w`](../core/pattern_search.w) and autoloads through `core/tungsten.w`. The [spec](../spec/compiler/pattern_search_spec.w) checks 32,385 exhaustive binary pairs, 500 randomized array pairs, Unicode strings, empty and duplicate patterns, and Aho–Corasick against direct enumeration. It runs through the native compiler, tree-walking interpreter, and Ruby implementation.
