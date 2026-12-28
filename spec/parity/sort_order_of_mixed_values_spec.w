# sort, min and max place values that <=> cannot compare: nil, false, true,
# numbers with NaN last, then the rest. They used to return such an array
# half sorted.
<< [3, nil, 1].sort == [nil, 1, 3]
<< [~2.5, true, nil, 7, false, -1].sort == [nil, false, true, -1, ~2.5, 7]
<< [[3, 0], [nil, 1], [1, 2]].sort == [[nil, 1], [1, 2], [3, 0]]
<< ["b", 2, "a", 1].sort
nan = ~0.0 / ~0.0
with_nan = [~2.0, nan, ~-1.0, nan, 0].sort
<< with_nan[0]
<< with_nan[1]
<< with_nan[2]
<< with_nan[3].nan? && with_nan[4].nan?
<< [2, nil, 1].max
<< [2, nil, 1].min == nil
<< (nil <=> 1) == nil
<< ([nil] <=> [1]) == nil
