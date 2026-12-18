#!/usr/bin/env python3
"""Generate golden encoder vectors from an independent reference implementation.

The reference is the open-source `encdec8b10b` Python package (pip install encdec8b10b),
which is not derived from the SystemVerilog in this repo. The testbench reads the file
this script writes and checks the RTL encoder and decoder against it, exhaustively.

Entry layout (21 bits, written as 6 hex digits, one per line):
  [7:0] data   [8] k   [9] rd_in (0 = RD-, 1 = RD+)   [19:10] code   [20] rd_out
code bit 0 is the first bit sent on the wire (the 'a' bit of abcdeifghj).
"""
import sys
from encdec8b10b import EncDec8B10B

K_CHARS = [0x1C, 0x3C, 0x5C, 0x7C, 0x9C, 0xBC, 0xDC, 0xFC, 0xF7, 0xFB, 0xFD, 0xFE]

def main(path):
    lines = []
    for rd in (0, 1):
        for k, chars in ((0, range(256)), (1, K_CHARS)):
            for d in chars:
                rd_out, code = EncDec8B10B.enc_8b10b(d, rd, k)
                word = d | (k << 8) | (rd << 9) | (code << 10) | (rd_out << 20)
                lines.append(f"{word:06x}")
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")
    print(f"wrote {len(lines)} vectors to {path}")

if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "sim/golden.mem")
