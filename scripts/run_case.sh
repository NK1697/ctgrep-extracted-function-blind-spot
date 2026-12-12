#!/bin/bash
# usage: run_case.sh <case.c> <outdir> [extra clang flags...]
# Compiles one case exactly the way CTgrep's scripts/run_one.sh instruments a
# build (-g, -mllvm -enable-mf-count-instr, IRCountInstr pass plugin), saves
# the JSON records and the object's disassembly, then runs CTgrep's analyzer.
set -euo pipefail
src=$1; out=$2; shift 2
: "${CTGREP_ROOT:?set CTGREP_ROOT to a CTgrep checkout with built plugins}"
: "${CC:?set CC to the CTgrep patched clang}"
mkdir -p "$out"
name=$(basename "$src" .c)
"$CC" -g -mllvm -enable-mf-count-instr \
      -fpass-plugin="$CTGREP_ROOT/llvm_tool/IRCountInstr.so" \
      "$@" -c "$src" -o "$out/$name.o" 2> "$out/$name.stderr"
grep '^{' "$out/$name.stderr" > "$out/$name.records.jsonl" || true
grep -v '^{' "$out/$name.stderr" > "$out/$name.log" || true
"$(dirname "$CC")/llvm-objdump" -d --no-show-raw-insn "$out/$name.o" > "$out/$name.objdump"
echo "### $name  flags: $*"
python3 -I "$(dirname "$0")/ctgrep_check.py" "$CTGREP_ROOT" "$out/$name.records.jsonl" 2>&1 | grep -v ' - INFO - '
echo "--- conditional branches in the object file:"
grep -E '>:|\sbt\s|\sj(a|ae|b|be|e|ne|g|ge|l|le|s|ns|p|np|o|no)\s|\sb\.[a-z]+\s|\scbn?z\s|\stbn?z\s|\scs(el|inc|etm)\s' "$out/$name.objdump"
