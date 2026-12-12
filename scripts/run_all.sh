#!/bin/bash
# Run every case under every configuration, with the upstream CTgrep analyzer
# and with the patched analyzer, and write results/summary.tsv.
#   CTGREP_ROOT=<upstream CTgrep checkout with plugins built>
#   CTGREP_PATCHED=<same checkout with analyzer-unmatched-functions.patch applied>
#   CC=<CTgrep patched clang 18>
set -uo pipefail
cd "$(dirname "$0")/.."
: "${CTGREP_ROOT:?}" "${CTGREP_PATCHED:?}" "${CC:?}"
PLUGIN=${PLUGIN:-$PWD/plugin/LateLoopOutliner.so}
X86="-target x86_64-linux-gnu -ffreestanding"
A64="-target aarch64-linux-gnu -ffreestanding"
A64FLAGS="-mllvm -select-opti-loop-cycle-gain-threshold=0 -mllvm -disable-loop-level-heuristics"  # CTGREP paper Table 1 (CLANGOVER on AArch64)
HC="-mllvm -hot-cold-split=true"
OUTL="-Xclang -load -Xclang $PLUGIN -fpass-plugin=$PLUGIN -mllvm -late-outline-funcs=poly_frommsg"
rm -rf results; mkdir -p results/upstream results/patched
printf "arch\tlevel\tcase\ttransformation\tnew_function\tbranch_in_object\tupstream_ctgrep\tpatched_ctgrep\n" > results/summary.tsv
run() {  # arch level case transform flags...
  local arch=$1 lvl=$2 case=$3 tr=$4; shift 4
  local tag="${arch}_${lvl}_${case}_${tr}"
  local up pa nf br
  CTGREP_ROOT=$CTGREP_ROOT scripts/run_case.sh "cases/$case.c" "results/upstream/$tag" "$@" -$lvl > "results/upstream/$tag.txt" 2>&1 || true
  CTGREP_ROOT=$CTGREP_PATCHED scripts/run_case.sh "cases/$case.c" "results/patched/$tag" "$@" -$lvl > "results/patched/$tag.txt" 2>&1 || true
  up=$(grep -c '^CTgrep verdict: FLAGGED' "results/upstream/$tag.txt"); [[ $up -gt 0 ]] && up="FLAGGED" || up="missed/none"
  pa=$(grep -c '^CTgrep verdict: FLAGGED' "results/patched/$tag.txt"); [[ $pa -gt 0 ]] && pa="FLAGGED" || pa="missed/none"
  nf=$(sed -n 's/^MIR functions with no IR record: //p' "results/upstream/$tag.txt")
  # secret-dependent branch present in object code? (line of the mask/select statement appears among MIR cjump lines)
  local ml; [[ $case == a_baseline ]] && ml=12 || ml=17   # source line of the constant-time mask/select statement
  br=$(grep -E "^  MIR .*cjump_lines=\[.*\b$ml\b" "results/upstream/$tag.txt" | sed -E 's/^  MIR ([^:]+):.*/\1/' | tr '\n' ' ')
  printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n" "$arch" "$lvl" "$case" "$tr" "${nf:-[]}" "${br:-none}" "$up" "$pa" >> results/summary.tsv
}
for lvl in O1 O2 O3 Os Oz; do
  run x86-64 $lvl a_baseline none $X86
  run x86-64 $lvl a_baseline late-outliner-plugin $X86 $OUTL
  run x86-64 $lvl b_hotcold none $X86
  run x86-64 $lvl b_hotcold hot-cold-split $X86 $HC
done
run AArch64 O3 a_baseline none+table1-flags $A64 $A64FLAGS
run AArch64 O3 a_baseline late-outliner-plugin+table1-flags $A64 $A64FLAGS $OUTL
run AArch64 O3 b_hotcold none+table1-flags $A64 $A64FLAGS
run AArch64 O3 b_hotcold hot-cold-split+table1-flags $A64 $A64FLAGS $HC
cat results/summary.tsv
