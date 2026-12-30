#!/bin/bash
set -eu
T=$(cd "$(dirname "$0")/.." && pwd)
cd "$T/../.."
export TUNGSTEN_BACKEND=clang TUNGSTEN_CACHE_DIR="$T/work/cache"
B="$T/work"
mkdir -p "$B"/{cache,big}
blood=${BLOOD:-"$PWD/build/lifetimes/dev/blood"}
export BLOOD_STD_STORE=${BLOOD_STD_STORE:-"$(dirname "$blood")/std-store"}
"$blood" --version
if [ ! -d "$B/blood-benchmarks" ]; then
  git clone https://github.com/anomalyco/blood-benchmarks.git "$B/blood-benchmarks"
  git -C "$B/blood-benchmarks" checkout --detach 0e90979cd3e180ba52350dc0aea21c9154237f90
fi
for k in nbody spectral-norm fannkuch-redux mandelbrot; do
  d="$B/blood-benchmarks/benches/clbg-kernels/$k"
  flags=(-O3)
  if [ "$k" = mandelbrot ]; then flags=(-O3 -ffp-contract=off); fi
  clang -march=native "${flags[@]}" "$d/c/main.c" -o "$B/$k-c"
  (cd "$d"; "$blood" build --release --lto=thin -o "$B/$k-blood"; "$blood" build --release -o "$B/$k-o3")
  opts=(--release)
  if [ "$k" = mandelbrot ]; then opts+=(--strict-math); fi
  bin/tungsten "${opts[@]}" -o "$B/$k-base" "$T/bench/base/${k//-/_}.w"
  bin/tungsten "${opts[@]}" -o "$B/$k-w" "$T/bench/${k//-/_}.w"
done
cp "$T/bench/mul.blood" "$B/big/main.blood"
printf 'Package {\n    name: "bigmul"\n    version: "0.1.0"\n    entry: "bigmul.main"\n}\n' > "$B/big/package.blood"
(cd "$B/big"; "$blood" build --release --lto=thin -o "$B/blood-mul")
clang -O3 -march=native -I/opt/homebrew/include -L/opt/homebrew/lib -lgmp "$T/bench/gmp_mul.c" -o "$B/gmp-mul"
bin/tungsten --release -o "$B/w-mul" "$T/bench/mul.w"
for name in grep diff wc forge forge_max encode; do
  bin/tungsten --release -o "$B/$name" "$T/bench/$name.w"
done
rustc -O "$T/bench/hello.rs" -o "$B/rust"
go build -o "$B/go" "$T/bench/hello.go"
