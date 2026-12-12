# Technical report: CTgrep does not analyze functions created after IR recording

**Affected:** CTgrep artifact, `github.com/chinggg/CTgrep`, commit `29ed6d703087dc68acd3d7d34d458d5e96a71688`. The logic is the same in all three supported LLVM versions, since it lives in the Python analyzer and the IR plugin.
**Paper:** J. Liu, L. Martínez Gavier, Z. Zhang, M. Böhme, G. Barthe, *Analyzing Compiler-induced Constant-time Violations with Compiler at Scale*, IACR ePrint 2026/2653 (IEEE S&P 2027).
**Type:** false negative (missed compiler-induced constant-time violation). This is a soundness gap of the analysis pipeline, not a bug in any cryptographic library.
**Status:** reported privately to the first authors before any public discussion.

## 1. Summary

CTgrep's control-flow oracle flags a conditional branch that is present in a function's fully optimized Machine IR but absent from its unoptimized LLVM IR (paper §4.3.3). Records from the two levels are joined per function, on `(function, file)`. If the Machine IR contains a function that had **no** unoptimized-IR record, the analyzer drops it without a warning. LLVM creates such functions whenever a pass extracts code into a new function after `IRCountInstr` has run. Examples are HotColdSplitting, CodeExtractor (used by BlockExtractor) and obfuscator outlining passes. A secret-dependent branch introduced inside the extracted code is then never reported.

We reproduce this with CTgrep's own patched clang 18, its `IRCountInstr` plugin and its unmodified analyzer, on the paper's motivating example (CLANGOVER). Upstream CTgrep reports **0 of 11** builds in which the leaking branch sits in an extracted function. A 20-line analyzer change reports **11 of 11**, and adds no reports for the other configurations.

## 2. Root cause

1. **The IR snapshot is taken before optimization.** `llvm_tool/IRCountInstr.cpp` (around line 289) records each function's branches at the start of the optimization pipeline. Functions created later by the middle end have no IR record.
2. **The Machine IR snapshot is taken at the end.** The backend recorder from `patches/ct-backend-18.patch` runs immediately before emission (after `addPreEmitPass2()`), so it does see the new functions (`f.cold.1`, `f.outlined`, …).
3. **The join drops unmatched functions.** In `scripts/analyzer.py`, `extract_problems()`:

   ```python
   for key, mf_obj in data_mf.items():
       # check data_ir not empty first as IRCountInstr may not work on edge cases, ...
       if not data_ir or (data_ir and key not in data_ir):
           continue
   ```

   `key` is `(function, file)`. For `decode_msg.cold.1` there is no IR key, so the function is skipped. `run.py` calls `extract_problems` in levels mode (line 74), and `compare_data` calls it in flag mode (analyzer.py lines 189 and 193), so both modes are affected.

The analyzer already has a fallback for the related case of inlined code. Machine branches are compared against *all* IR branch lines of the same file (`cond_lines_by_file`), because inlined code has no IR in the caller. Extracted functions are the mirror image of inlined code, but they never reach that fallback.

The paper's limitations section (§9) discusses oracle incompleteness, using a future loop-idiom-to-`memcmp` rewrite as its example, and GCC coverage. It does not mention compiler-created functions. It also states: "we are not aware of a real-world example that CTgrep fails to detect".

## 3. Reproducer

All builds use CTgrep's instrumentation, exactly as in `scripts/run_one.sh`: `-g -mllvm -enable-mf-count-instr -fpass-plugin=llvm_tool/IRCountInstr.so`. We also add `-ffreestanding` so that no target sysroot is needed.

| Case | Source | Transformation that creates a function |
|---|---|---|
| A | `cases/a_baseline.c`: CLANGOVER `poly_frommsg` (paper Fig. 1) | none (control) |
| A + late outliner | same | `plugin/LateLoopOutliner.so`: LLVM `CodeExtractor` on each top-level loop at `OptimizerLastEP`. This models a late obfuscator outlining pass, or BlockExtractor |
| B | `cases/b_hotcold.c`: same kernel inside `if (rare) { log_rare_event(); … }`, where `log_rare_event` is `__attribute__((cold))` | none (control) |
| B + hot-cold split | same | stock flag `-mllvm -hot-cold-split=true` (LLVM HotColdSplitting) |

Targets: x86-64 at -O1, -O2, -O3, -Os and -Oz, where CLANGOVER appears with no extra flags (paper Table 1). AArch64 at -O3 with the paper's Table 1 flags `-select-opti-loop-cycle-gain-threshold=0 -disable-loop-level-heuristics`.

**Example (B + hot-cold split, x86-64 -O2):**

```
IR records (functions): ['decode_msg']
MIR records (functions): ['decode_msg', 'decode_msg.cold.1']
MIR functions with no IR record: ['decode_msg.cold.1']
  MIR decode_msg: cjump_lines=[12]
  MIR decode_msg.cold.1: cjump_lines=[14, 14, 17, 17, 17, 17, 17, 17, 17, 17, 14, 14]
CTgrep verdict: NOTHING FLAGGED
```

Line 17 is `r[8 * i + j] = mask & ((KYBER_Q + 1) / 2);`. The object code of `decode_msg.cold.1` contains the CLANGOVER pattern: a conditional jump on each message bit. The same source without `-hot-cold-split` is flagged in `decode_msg` at line 17.

**Example (A + late outliner, AArch64 -O3 + Table 1 flags):** `poly_frommsg.outlined` contains `TBZW $w10, 0..7` on the message byte (line 12), so it branches on each secret bit. Upstream CTgrep reports nothing. The patched analyzer flags `poly_frommsg.outlined`, line 12.

## 4. Results

The complete matrix is in [`results/summary.tsv`](results/summary.tsv), and the raw records, disassembly and verdicts for every run are in `results/upstream/` and `results/patched/`.

- **Control builds (6 for A, 6 for B):** upstream and patched CTgrep flag all 12.
- **Builds where a new function holds the leaking branch (11):** upstream flags **0/11**, patched flags **11/11**. Each flagged line is the mask statement.
- **One build with no leak to miss:** AArch64 B with hot-cold split. The cold function contained no branch on the mask line, so neither version reports anything, which is correct.
- **No new reports elsewhere:** the patch flagged nothing in the control builds beyond what upstream already reported.

## 5. Scope and limits (what this does *not* claim)

- **Not a general CT-tool problem.** Binary-level or dynamic tools that follow execution (ctgrind, Microwalk, dudect, Binsec/Rel from an entry point) reach the extracted code. The gap is specific to the per-function IR/MIR join.
- **The stock-flag trigger is not a default.** HotColdSplitting is off by default in clang 18 (it is in CTgrep's candidate flag list, `tools/mllvmflags*.txt`, but not in its problematic list). The extracted region also has to be cold. In real libraries this matters mainly on error and rare paths, under PGO/FDO-driven splitting, or with tools that outline code (obfuscators, custom pass plugins, BlockExtractor-based tooling).
- **No new library finding.** We show the analyzer would miss such a case. We have not found a real library function in which CTgrep's published results missed a leak for this reason. It is consistent, though, that none of the 467 recorded result CSV files in the artifact names a `.cold.N`, `outlined_ir_func_*` or `OUTLINED_FUNCTION_*` function.
- **MachineOutliner is not a branch vector.** It outlines only straight-line sequences within one basic block and refuses terminators with successors (`MachineOutliner.cpp`, `TargetInstrInfo::getOutliningType`). It can therefore never move a conditional branch, although it could in principle move a `csel`-addressed load that is relevant to the `mmem` oracle. MachineFunctionSplitter keeps split blocks in the same MachineFunction, so it is not affected either.
- **The `is_trivial` name filter.** The analyzer also skips any function whose name contains "test", "helper" and similar words. This is a separate, documented heuristic and is not what causes the misses above.

## 6. Suggested fixes

1. **Analyzer fallback (implemented, `patches/analyzer-unmatched-functions.patch`).** When a Machine IR function has no IR record but its file does, warn and check it against the file-level IR branch lines. This is the existing fallback for inlined code. It is cheap and keeps existing results unchanged.
2. **Map extracted functions to their origin.** Extracted functions keep debug locations pointing into the original source, and HotColdSplitting/CodeExtractor names follow `parent.cold.N` / `parent.<suffix>`. The analyzer could join an unmatched function to its parent's IR record, using the `DISubprogram` scope or the name prefix. This is more precise than file-level matching.
3. **Report unmatched functions explicitly.** Even without either change, logging "N machine functions had no IR record" would turn a silent miss into a visible coverage note.
4. **Paper.** A sentence in §9 noting that functions created after IR recording are compared at file level (with fix 1) or not analyzed (without it).

## 7. Environment

- CTgrep `29ed6d7`. LLVM `release/18.x` @ `3b5b5c1ec4a3` (18.1.8) with `patches/ct-backend-18.patch`, built natively (X86 and AArch64 targets) with the same CMake options as the artifact Dockerfile.
- Ubuntu 24.04, x86-64 host. Python 3.12. LLVM's `llvm-objdump` for disassembly.
