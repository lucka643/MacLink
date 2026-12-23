#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
base="${MLX_ROOT:-$PWD/.build/mlx/mlx}"
dest="${1:-$PWD/.build/bench}"
mkdir -p "$dest"/{Helpers,Frameworks,Resources}
xcrun clang++ -O3 -std=c++20 -mmacosx-version-min=27.0 -I"$base/include" benchmark/worker.cpp -L"$base/lib" -lmlx -Wl,-rpath,@executable_path/../Frameworks -o "$dest/Helpers/LinkBench"
cp "$base"/lib/{libmlx.dylib,libjaccl.dylib} "$dest/Frameworks/"
cp "$base/lib/mlx.metallib" "$dest/Resources/"
ln -sf ../Resources/mlx.metallib "$dest/Frameworks/mlx.metallib"
cp "$base"/../mlx-0.33.0.dist-info/licenses/LICENSE "$dest/Resources/MLX-LICENSE.txt"
for file in "$dest"/Frameworks/lib{mlx,jaccl}.dylib "$dest/Helpers/LinkBench"; do codesign --force -s - "$file"; done
