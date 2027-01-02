#!/bin/sh
# Require a standalone binary so the worker count is meaningful.
set -eu
bin=${1:?usage: prewarm_spec.sh SATORI_BINARY}
dir=$(mktemp -d "${TMPDIR:-/tmp}/satori-warm.XXXXXXXX")
trap 'rm -rf "$dir"' EXIT
unset SATORI_BIN SATORI_IN_SUBBUILD SATORI_NO_CACHE
export SATORI_CACHE_DIR="$dir/cache"
echo '+ first : 1 = 1 := by rfl' > "$dir/one.sat"
echo '+ second : 2 = 2 := by rfl' > "$dir/two.sat"
printf 'import one\nimport two\n+ third : 1 = 1 := by exact first\n' > "$dir/three.sat"
echo 'import three' > "$dir/main.sat"
warm() {
  "$bin" warm -j "$1" "$dir/main.sat" > "$dir/log"
  grep -q "$2 built, 0 failed, .* $3 processes" "$dir/log"
}
warm 2 3 2
warm 2 0 0
echo '+ first : 1 = 1 := by decide' > "$dir/one.sat"
warm 1 2 1

# A single lane recycles its process after 16 requests. No modules are
# skipped at the boundary, and every result must survive a fresh warmup.
: > "$dir/main.sat"
i=1
while [ "$i" -le 17 ]; do
  echo "import item$i" >> "$dir/main.sat"
  echo "+ fact$i : $i = $i := by rfl" > "$dir/item$i.sat"
  i=$((i+1))
done
warm 1 17 2
warm 1 0 0

# A later module in the same worker cannot borrow the previous one's theorem.
printf 'import a\nimport b\n' > "$dir/main.sat"
echo '+ private_fact : 7 = 7 := by rfl' > "$dir/a.sat"
echo '+ leaked : 7 = 7 := by exact private_fact' > "$dir/b.sat"
if "$bin" warm -j 1 "$dir/main.sat" > "$dir/log"; then
  echo "worker leaked an unimported declaration" >&2
  exit 1
fi
grep -q '1 built, 1 failed, .* 1 processes' "$dir/log"
# The queue must leave a dependent unbuilt if its prerequisite fails.
echo 'import b' > "$dir/depends.sat"
echo 'import depends' > "$dir/main.sat"
if "$bin" warm -j 2 "$dir/main.sat" > "$dir/log"; then
  echo "built a module with a failed dependency" >&2
  exit 1
fi
grep -q '0 built, 2 failed, .* 1 processes' "$dir/log"
echo 'import no_such_satori_module' > "$dir/main.sat"
if "$bin" warm -j 2 "$dir/main.sat" > "$dir/log"; then
  echo "missed missing import" >&2
  exit 1
fi
grep -q 'no_such_satori_module' "$dir/log"
test -z "$(find "$dir/cache" -name 'workers*' -print)"
echo "Satori worker reuse, isolation and invalidation passed"
