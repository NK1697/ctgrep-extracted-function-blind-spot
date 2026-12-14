# CTgrep skips functions created after IR recording

This repository documents a coverage gap in **CTgrep** (Liu, Martínez Gavier, Zhang, Böhme, Barthe, *Analyzing Compiler-induced Constant-time Violations with Compiler at Scale*, IACR ePrint 2026/2653, IEEE S&P 2027), with a reproducer that uses CTgrep's own instrumented compiler and analyzer, and a proposed fix.

**In one sentence:** CTgrep compares conditional branches in each function's *unoptimized LLVM IR* with those in its *final Machine IR*, joined on `(function, file)`. A machine function that did not exist when the IR was recorded has no IR record and is **silently skipped** (`scripts/analyzer.py`, lines 53–55 at commit `29ed6d7`). Any compiler-introduced secret-dependent branch inside such a function goes unreported.

Functions like that are created by stock LLVM passes that run after the IR snapshot: HotColdSplitting (`f.cold.N`), CodeExtractor and BlockExtractor, and the function-outlining passes of LLVM-based obfuscators.

> **Status (2026-12-14):** Reported to the CTgrep authors, who replied promptly. The `artifact` branch intentionally keeps the paper's original analysis, and extracted functions do not arise in the configurations the paper studied. The rewritten CTgrep on the [`dev` branch](https://github.com/chinggg/CTgrep/tree/dev), which matches machine code against source locations across the whole translation unit, already reports these cases. We confirmed this for `dev` @ `c462c79` with stock clang 18: `ctgrep scan` reports `b_hotcold.c:17:24 cjump decode_msg.cold.1` under `-O2 -mllvm -hot-cold-split=true`. This repository documents the behaviour of the paper artifact (commit `29ed6d7`) only.

## Result

On CTgrep's own motivating example (the CLANGOVER kernel, ML-KEM `poly_frommsg`):

| | upstream CTgrep | CTgrep + proposed patch |
|---|---|---|
| Kernel compiled normally (x86-64 -O1/-O2/-O3/-Os/-Oz; AArch64 -O3 with the paper's Table 1 flags) | flagged 6/6 | flagged 6/6 |
| Same kernel, but the region holding the leaking branch is moved into a new function (stock `-mllvm -hot-cold-split=true`, or a late CodeExtractor pass) | **flagged 0/11** | flagged 11/11 |

In every one of those 11 builds, the disassembly shows the secret-dependent branch (`bt`/`jae` on x86-64, `tbz`/`tbnz` on AArch64) inside the new function. One further configuration (AArch64, HotColdSplitting) produced no leaking branch at all, so there was nothing to miss. The full matrix is below and in [`results/summary.tsv`](results/summary.tsv).

See **[REPORT.md](REPORT.md)** for the full technical write-up.

## Reproduce (about 2 minutes once CTgrep's patched clang is available)

Requirements: CTgrep's patched Clang/LLVM 18. Either use the published image `ghcr.io/chinggg/ctgrep:clang18`, or build it from `patches/ct-backend-18.patch` as in CTgrep's Dockerfile. You also need CTgrep's plugins (`make plugins`) and Python 3.

```sh
git clone https://github.com/chinggg/CTgrep ctgrep && (cd ctgrep && git checkout 29ed6d7 && make plugins)
cp -r ctgrep ctgrep-patched && (cd ctgrep-patched && git apply ../this-repo/patches/analyzer-unmatched-functions.patch)
cd this-repo
LLVM_CONFIG=llvm-config CXX=clang++ plugin/build.sh          # the late-outliner plugin (case D)
CC=$(which clang) CTGREP_ROOT=../ctgrep CTGREP_PATCHED=../ctgrep-patched scripts/run_all.sh
```

To run a single case by hand:

```sh
CC=$(which clang) CTGREP_ROOT=../ctgrep scripts/run_case.sh cases/b_hotcold.c out \
   -target x86_64-linux-gnu -ffreestanding -O2 -mllvm -hot-cold-split=true
# -> "MIR functions with no IR record: ['decode_msg.cold.1']"
# -> "CTgrep verdict: NOTHING FLAGGED", although decode_msg.cold.1 contains bt/jae on the secret bit
```

`scripts/run_case.sh` instruments the build exactly as CTgrep's `scripts/run_one.sh` does (`-g -mllvm -enable-mf-count-instr -fpass-plugin=llvm_tool/IRCountInstr.so`). It then calls CTgrep's unmodified `analyzer.extract_problems`, the function that `scripts/run.py` uses in both levels mode and flag mode.

## Contents

| Path | What it is |
|---|---|
| `REPORT.md` | Technical report: root cause, reproducer, results, scope, suggested fixes |
| `cases/a_baseline.c` | CLANGOVER kernel (CTgrep paper, Fig. 1) |
| `cases/b_hotcold.c` | Same kernel on a path that HotColdSplitting extracts |
| `plugin/LateLoopOutliner.cpp` | ~80-line pass plugin: moves top-level loops of named functions into new functions using LLVM's CodeExtractor at `OptimizerLastEP`. It models a late obfuscator outlining pass |
| `scripts/run_case.sh`, `scripts/ctgrep_check.py`, `scripts/run_all.sh` | Drivers that call CTgrep's own instrumentation and analyzer |
| `patches/analyzer-unmatched-functions.patch` | Proposed fix to `scripts/analyzer.py` |
| `results/` | Raw outputs: JSON records, disassembly and analyzer verdicts for every run |

## Full results (CTgrep commit 29ed6d7, patched LLVM 18.1.8, `release/18.x` at 3b5b5c1)

`branch_in_object` lists the machine functions whose cjump lines include the source line of the constant-time mask statement, i.e. where the compiler-introduced branch actually is.

| arch | level | case | transformation | new_function | branch_in_object | upstream_ctgrep | patched_ctgrep |
|---|---|---|---|---|---|---|---|
| x86-64 | O1 | a_baseline | none | [] | poly_frommsg | FLAGGED | FLAGGED |
| x86-64 | O1 | a_baseline | late-outliner-plugin | ['poly_frommsg.outlined'] | poly_frommsg.outlined | missed/none | FLAGGED |
| x86-64 | O1 | b_hotcold | none | [] | decode_msg | FLAGGED | FLAGGED |
| x86-64 | O1 | b_hotcold | hot-cold-split | ['decode_msg.cold.1'] | decode_msg.cold.1 | missed/none | FLAGGED |
| x86-64 | O2 | a_baseline | none | [] | poly_frommsg | FLAGGED | FLAGGED |
| x86-64 | O2 | a_baseline | late-outliner-plugin | ['poly_frommsg.outlined', 'poly_frommsg.outlined.1'] | poly_frommsg.outlined | missed/none | FLAGGED |
| x86-64 | O2 | b_hotcold | none | [] | decode_msg | FLAGGED | FLAGGED |
| x86-64 | O2 | b_hotcold | hot-cold-split | ['decode_msg.cold.1'] | decode_msg.cold.1 | missed/none | FLAGGED |
| x86-64 | O3 | a_baseline | none | [] | poly_frommsg | FLAGGED | FLAGGED |
| x86-64 | O3 | a_baseline | late-outliner-plugin | ['poly_frommsg.outlined'] | poly_frommsg.outlined | missed/none | FLAGGED |
| x86-64 | O3 | b_hotcold | none | [] | decode_msg | FLAGGED | FLAGGED |
| x86-64 | O3 | b_hotcold | hot-cold-split | ['decode_msg.cold.1'] | decode_msg.cold.1 | missed/none | FLAGGED |
| x86-64 | Os | a_baseline | none | [] | poly_frommsg | FLAGGED | FLAGGED |
| x86-64 | Os | a_baseline | late-outliner-plugin | ['poly_frommsg.outlined'] | poly_frommsg.outlined | missed/none | FLAGGED |
| x86-64 | Os | b_hotcold | none | [] | decode_msg | FLAGGED | FLAGGED |
| x86-64 | Os | b_hotcold | hot-cold-split | ['decode_msg.cold.1'] | decode_msg.cold.1 | missed/none | FLAGGED |
| x86-64 | Oz | a_baseline | none | [] | poly_frommsg | FLAGGED | FLAGGED |
| x86-64 | Oz | a_baseline | late-outliner-plugin | ['poly_frommsg.outlined'] | poly_frommsg.outlined | missed/none | FLAGGED |
| x86-64 | Oz | b_hotcold | none | [] | decode_msg | FLAGGED | FLAGGED |
| x86-64 | Oz | b_hotcold | hot-cold-split | ['decode_msg.cold.1'] | decode_msg.cold.1 | missed/none | FLAGGED |
| AArch64 | O3 | a_baseline | none+table1-flags | [] | poly_frommsg | FLAGGED | FLAGGED |
| AArch64 | O3 | a_baseline | late-outliner-plugin+table1-flags | ['poly_frommsg.outlined'] | poly_frommsg.outlined | missed/none | FLAGGED |
| AArch64 | O3 | b_hotcold | none+table1-flags | [] | decode_msg | FLAGGED | FLAGGED |
| AArch64 | O3 | b_hotcold | hot-cold-split+table1-flags | ['decode_msg.cold.1'] | none | missed/none | missed/none |

## Origin

This came up during an independent study of how LLVM obfuscation (O-MVLL 1.11, AArch64, clang 21) interacts with compiler-induced constant-time violations. With O-MVLL's `function_outline` pass scheduled late in the pipeline, a branch-level oracle reimplementing CTgrep's rule stopped reporting a leak at BearSSL `check_scalar` (CTgrep finding #10), although a dynamic trace still showed the secret-dependent branch. Running LLVM's BlockExtractor reproduced the same miss without the obfuscator. This repository isolates that mechanism with CTgrep's own artifact and stock compiler flags.

## Author

Nirav ([@NK1697](https://github.com/NK1697)). The report and reproducer were prepared with AI assistance (Claude); all results were produced by running the scripts in this repository.
