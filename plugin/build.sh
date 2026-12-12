#!/bin/bash
# Build the plugin against CTgrep's patched LLVM 18 (same as llvm_tool/build.sh).
set -euo pipefail
cd "$(dirname "$0")"
LLVM_CONFIG=${LLVM_CONFIG:-llvm-config}
CXX=${CXX:-clang++}
$CXX -O2 -fPIC -shared $($LLVM_CONFIG --cxxflags) $($LLVM_CONFIG --ldflags) LateLoopOutliner.cpp -o LateLoopOutliner.so
ls -l LateLoopOutliner.so
