#!/bin/sh
set -eu
bin=${1:?usage: sparse_spec.sh SATORI_BINARY}
dir=$(mktemp -d "${TMPDIR:-/tmp}/satori-table.XXXXXXXX")
trap 'rm -rf "$dir"' EXIT
cat > "$dir/table.sat" <<'SAT'
-> tab (i j : ℕ) : ℚ := [i;0=>[j;2=>-1,7=>(1/2)],9=>[j;1=>4]]
+ equivalent (i j : ℕ) : tab i j =
    if i = 0 then (if j = 2 then -1 else if j = 7 then (1/2) else 0)
    else if i = 9 then (if j = 1 then 4 else 0) else 0 := by rfl
+ sample : tab 0 7 = 1/2 ∧ tab 9 1 = 4 ∧ tab 49 3 = 0 := by decide
SAT
"$bin" --audit --no-cache "$dir/table.sat" > "$dir/log" || { cat "$dir/log"; exit 1; }
for keys in '2=>1,2=>5' '2=>1,0=>3' '1=>1,-3=>2' 'a=>3' ''; do
  echo "-> bad (i : ℕ) : ℕ := [i;$keys]" > "$dir/bad.sat"
  if "$bin" --no-cache "$dir/bad.sat" > "$dir/log"; then
    echo "accepted malformed table [$keys]" >&2
    exit 1
  fi
  grep -q 'sparse' "$dir/log"
done
echo "Sparse lookup, expansion and rejection checks passed"
