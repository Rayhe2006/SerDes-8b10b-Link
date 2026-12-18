# 8b/10b SerDes Link in SystemVerilog

A small, fully simulated serial link: parallel bytes go in, a single serial bit stream comes out, and a receiver that starts listening at a random moment finds the word boundary, decodes the stream, and flags corrupted bits. Everything is RTL in SystemVerilog, verified with a self-checking testbench against an independent reference.

```
                 bit clock domain (one clock = one bit on the wire)
  byte + K  ┌─────────────────────────────┐  serial    ┌──────────┐   serial   ┌───────────────────────────────┐  byte + K
  ────────► │ serdes_tx                   │ ─────────► │ channel  │ ─────────► │ serdes_rx                     │ ─────────►
            │  enc_8b10b ► serializer     │            │ (delay + │            │  10-bit window ► comma align  │  + code_err
            │  (keeps running disparity)  │            │ bit flip)│            │  ► dec_8b10b (checks disparity)│  + disp_err
            └─────────────────────────────┘            └──────────┘            └───────────────────────────────┘  + locked, slip
```

## What it does

| Block | File | Job |
|---|---|---|
| Encoder | `rtl/enc_8b10b.sv` | Maps each 8-bit byte (or one of 12 control characters) to a 10-bit code word, choosing between two alternate forms so the stream stays DC-balanced (running disparity). |
| Serializer | `rtl/serializer.sv` | Loads a 10-bit word and shifts it out one bit per clock, first bit first. |
| Transmitter | `rtl/serdes_tx.sv` | Encoder + serializer + the running-disparity register. |
| Channel | `rtl/channel_model.sv` | A fixed bit delay and a controllable single-bit error. Models a wire, nothing more. |
| Receiver | `rtl/serdes_rx.sv` | Slides a 10-bit window over the incoming bits, finds the K28.5 comma to learn where words start, then emits a decoded character every 10 bits. Re-aligns if a comma shows up out of phase. |
| Decoder | `rtl/dec_8b10b.sv` | Maps a 10-bit word back to a character and reports `code_err` (not a legal word) or `disp_err` (legal word, wrong running disparity). |

## How it is verified

`tb/tb_serdes.sv` runs three tests and prints `RESULT: PASS` or `RESULT: FAIL`.

1. **Exhaustive codec check against an independent reference.** The golden vectors in `vectors/golden.mem` come from the open-source Python package `encdec8b10b`, not from this repo's RTL (`scripts/gen_golden.py`). The testbench checks the encoder and decoder on all 256 data characters and 12 control characters at both running disparities, then feeds the decoder all 1024 possible 10-bit words at both disparities.
2. **Loopback with random traffic at every word alignment.** The receiver is released 0 to 9 bit-clocks after the transmitter, so each of the 10 possible alignments is tested. A scoreboard compares every received character with what was sent. A monitor on the serial pin checks the longest run of equal bits and the DC balance.
3. **Single-bit error injection.** One bit is flipped in each of 300 trials. The testbench counts how many are caught and checks that clean data never raises a flag.

### Measured results (Icarus Verilog 12, fixed random seed)

| Check | Result |
|---|---|
| Encoder and decoder vs reference | 536 + 536 vectors, 0 mismatches |
| Illegal 10-bit words flagged as `code_err` | 1120 of 1120 |
| Legal words at the wrong running disparity flagged as `disp_err` | 392 of 392 |
| Loopback, all 10 alignments, 2000 characters each | 20000 characters, 0 errors |
| Longest run of equal bits on the wire | 5 (the 8b/10b limit) |
| Running digital sum | stays within -3 to +3, and is exactly -1 or +1 at every word boundary |
| Injected single-bit errors caught | 300 of 300; 295 within about 4 words, slowest 137 bit-clocks |
| False alarms on clean data | 0 |

The slow cases are the point of the disparity check: a bit flip that turns one legal word into another legal word is invisible on its own, and is only caught when the wrong running-disparity bookkeeping later contradicts the stream.

### The testbench can fail

`python3 scripts/run_sim.py --mutation-check` breaks the design in seven known ways (a wrong table entry, a dropped A7 rule, a missing disparity update, K28.5 not recognised as a control character, the disparity check removed, the serializer sending the wrong bit first, a mistyped comma) and confirms the testbench fails each time. All seven are caught.

## Run it

Needs Icarus Verilog 12 or newer and Python 3.

```bash
sudo apt install iverilog        # or: brew install icarus-verilog
python3 scripts/run_sim.py                  # run everything
python3 scripts/run_sim.py --mutation-check # also prove the testbench catches bugs
python3 scripts/run_sim.py --vcd            # write sim/serdes.vcd for GTKWave
pip install encdec8b10b && make golden      # regenerate the reference vectors
```

## Design notes

- **Bit order.** `code[0]` is the `a` bit of `abcdeifghj` and is the first bit on the wire, so the serializer shifts right and the receiver's window fills from the top.
- **Running disparity.** 0 means RD- (more 0s sent so far), 1 means RD+. Each 6-bit and 4-bit block either has equal 0s and 1s or moves the disparity by 2, and the encoder picks the alternate form that moves it back toward zero.
- **Word alignment.** K28.5 (`0011111010` at RD-, `1100000101` at RD+) contains the comma pattern, which cannot appear across the boundary of two legal symbols. When the receiver (re)acquires alignment it also takes its starting running disparity from the comma, since it has no history.
- **K28.7 is not used in the random traffic.** K28.7 can form a false comma with some neighbouring characters; the random-traffic test found it breaking alignment before it was excluded. Standards that use 8b/10b avoid sending K28.7 for this reason.
- **Decoder method.** The decoder maps the 6b and 4b blocks back to a character, re-encodes it at both running disparities, and compares with the received word. That makes `code_err` exactly "not in the table", which test 1 confirms across all 1024 words.

## What this is not

This is a digital, bit-synchronous model of a SerDes. It does **not** include clock and data recovery, a PLL, equalization, jitter or noise, analog behaviour of the channel, or a gate-level or ASIC synthesis flow. The receiver assumes it samples on the transmitter's bit clock. The channel is a delay and a single bit-flip. These are the natural next steps toward a real high-speed link.

## Layout

```
rtl/       enc_8b10b, dec_8b10b, serializer, serdes_tx, serdes_rx, channel_model
tb/        tb_serdes.sv  (self-checking testbench)
vectors/   golden.mem    (reference vectors)
scripts/   run_sim.py, gen_golden.py
Makefile
```
