#!/usr/bin/env python3
"""Compile and run the SerDes testbench with Icarus Verilog, then summarise the result.

  python3 scripts/run_sim.py                 build, run, print the summary
  python3 scripts/run_sim.py --vcd           also write sim/serdes.vcd (open with GTKWave)
  python3 scripts/run_sim.py --mutation-check
        Break the design in several known ways, one at a time, and confirm the testbench
        FAILS each time. A testbench that cannot fail proves nothing.

Exit status is 0 only if every requested check passed.
"""
import argparse
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RTL = sorted((ROOT / "rtl").glob("*.sv"))
TB = ROOT / "tb" / "tb_serdes.sv"


def run(rtl_files, extra_args=(), cwd=ROOT):
    out = Path(tempfile.mkdtemp()) / "tb.vvp"
    cmd = ["iverilog", "-g2012", "-o", str(out), *map(str, rtl_files), str(TB)]
    comp = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    if comp.returncode != 0:
        return None, comp.stdout + comp.stderr
    sim = subprocess.run(["vvp", "-n", str(out), *extra_args], cwd=cwd,
                         capture_output=True, text=True, timeout=600)
    return sim.stdout, sim.stderr


def verdict(text):
    if text is None:
        return "COMPILE_ERROR"
    m = re.search(r"RESULT: (PASS|FAIL)", text)
    return m.group(1) if m else "NO_RESULT"


# (name, file, old text, new text)
MUTATIONS = [
    ("encoder: wrong 6b code for D3 at RD+", "enc_8b10b.sv",
     "5'd3 : t6 = {6'b110001, 6'b110001};", "5'd3 : t6 = {6'b110001, 6'b110011};"),
    ("encoder: D.x.A7 rule drops x=18", "enc_8b10b.sv",
     "x == 5'd17 || x == 5'd18 || x == 5'd20", "x == 5'd17 || x == 5'd20"),
    ("encoder: running disparity not updated after the 4b block", "enc_8b10b.sv",
     "rd_out = (ones4(b4) == 3'd3) ? 1'b1 :\n                 (ones4(b4) == 3'd1) ? 1'b0 : rd_mid;",
     "rd_out = rd_mid;"),
    ("decoder: K28.5 not recognised as a control character", "dec_8b10b.sv",
     "k    = is_k28 | k_x7;", "k    = (is_k28 && x != 5'd28) | k_x7;"),
    ("decoder: disparity check removed", "dec_8b10b.sv",
     "disp_err = !ok_same &&  ok_opp;", "disp_err = 1'b0;"),
    ("serializer: sends the most significant bit first", "serializer.sv",
     "assign ser_out  = sh[0];", "assign ser_out  = sh[9];"),
    ("receiver: comma pattern mistyped", "serdes_rx.sv",
     "K285_NEG = 10'h17C;", "K285_NEG = 10'h17D;"),
]


def mutation_check():
    ok = True
    for name, fname, old, new in MUTATIONS:
        tmp = Path(tempfile.mkdtemp())
        files = []
        for f in RTL:
            dst = tmp / f.name
            text = f.read_text()
            if f.name == fname:
                if old not in text:
                    print(f"  [setup error] pattern not found for: {name}")
                    ok = False
                    continue
                text = text.replace(old, new)
            dst.write_text(text)
            files.append(dst)
        out, err = run(files)
        v = verdict(out)
        caught = v in ("FAIL", "COMPILE_ERROR")
        ok &= caught
        print(f"  {'caught' if caught else 'MISSED'}  {name}  (testbench said {v})")
        shutil.rmtree(tmp, ignore_errors=True)
    return ok


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--vcd", action="store_true")
    ap.add_argument("--mutation-check", action="store_true")
    args = ap.parse_args()

    if shutil.which("iverilog") is None or shutil.which("vvp") is None:
        sys.exit("iverilog/vvp not found. Install Icarus Verilog (for example: sudo apt install iverilog).")

    (ROOT / "sim").mkdir(exist_ok=True)
    out, err = run(RTL, ["+vcd"] if args.vcd else [])
    if out is None:
        print(err)
        sys.exit(1)
    print("\n".join(l for l in out.splitlines() if "$finish called" not in l))
    ok = verdict(out) == "PASS"

    if args.mutation_check:
        print("\nMutation check (each broken design must make the testbench fail):")
        ok &= mutation_check()

    print("\nOVERALL:", "PASS" if ok else "FAIL")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
