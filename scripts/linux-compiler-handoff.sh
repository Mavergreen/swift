#!/bin/sh
# platform: host-agnostic -- writes the Linux bootstrap archive with tar and zstd
# usage: sh scripts/linux-compiler-handoff.sh <archive> <build-dir>
set -eu
[ "$#" = 2 ] || { echo "usage: $0 <archive> <build-dir>" >&2; exit 2; }
tar --zstd -cf "$1" -C "$2" work/toolchain-linux work/llvm-build work/llvm-project \
  work/swift-linux/bin work/builtins-x86/lib/darwin/libclang_rt.osx.a out/llvm
