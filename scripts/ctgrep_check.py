#!/usr/bin/env python3
"""Run CTgrep's own differential oracle (scripts/analyzer.py:extract_problems)
on one JSON record file produced by the patched clang + IRCountInstr plugin,
and report which machine functions were analysed, which were skipped because
they have no IR record, and the flagged cjump candidates.

usage: ctgrep_check.py <CTGREP_ROOT> <records.jsonl>
"""
import sys, os, json
ctgrep_root, records = sys.argv[1], sys.argv[2]
sys.path.insert(0, os.path.join(ctgrep_root, "scripts"))
import analyzer  # CTgrep's analyzer, unmodified (or patched, if CTGREP_ROOT points to a patched copy)

data = analyzer.load_json_data(records)
ir = data.get("IRCountInstr", {})
mf = data.get("MFCountInstr", {})
print(f"IR records (functions): {sorted(k[0] for k in ir)}")
print(f"MIR records (functions): {sorted(k[0] for k in mf)}")
skipped = sorted(k[0] for k in mf if k not in ir)
print(f"MIR functions with no IR record: {skipped}")
for k in sorted(mf):
    print(f"  MIR {k[0]}: cjump_lines={mf[k].get('cjump_lines', [])}")
problems = analyzer.extract_problems(data)
if not problems:
    print("CTgrep verdict: NOTHING FLAGGED")
for key, p in sorted(problems.items()):
    cj = sorted({(c["line"], c["source"].strip()) for c in p.get("introduced_cjumps", [])})
    print(f"CTgrep verdict: FLAGGED {key[0]}: introduced cjump at " + "; ".join(f"line {l}: {s}" for l, s in cj))
