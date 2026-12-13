# Two independent memoized integer recurrences and the signed tag limits.
fn accumulate(n)
  return -17 if n < 1
  n + accumulate(n - 1)

fn blend(n)
  return n if n < 3
  blend(n - 2) + blend(n - 3)

<< accumulate(24)
<< blend(30)
<< accumulate(8)
<< blend(27)
<< -140737488355328
<< 140737488355327
