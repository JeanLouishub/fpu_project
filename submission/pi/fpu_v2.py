"""FPU accelerator on the DE0-Nano, v2 protocol (several operations per reset).

SPI registers seen by the v2 ARM program (rtl_v2/MyProgram_Pipelined.s):
  index 0          : header  [3:0] N (number of operations), [4] mode
  single-op mode   : index 1 = op, then A_k = index 2+2k, B_k = index 3+2k   (N <= 7)
  mixed-op mode    : op_k = index 1+3k, A_k = index 2+3k, B_k = index 3+3k    (N <= 5)
  results          : result_k = index k (ARM -> Pi side)
Longer lists are split into several batches automatically.

Usage:
  python3 fpu_v2.py 1 + 2  3 + 4  6 - 5  18 / 9
  python3 fpu_v2.py 1.5 '*' 2.25  10 / 4 --loop      (repeat forever, handy while arming Signal Tap)
"""
import sys
import time

from fpu import OPS, compute, float_to_bits, reference, same


if __name__ == "__main__":
    args = [x for x in sys.argv[1:] if x != "--loop"]
    loop = "--loop" in sys.argv
    if len(args) == 0 or len(args) % 3 != 0 or any(op not in OPS for op in args[1::3]):
        print(__doc__)
        sys.exit(1)

    operations = [(float(args[k]), args[k + 1], float(args[k + 2])) for k in range(0, len(args), 3)]
    while True:
        for (a, op, b), result in zip(operations, compute(operations)):
            expected = reference(a, op, b)
            status = "ok" if same(result, expected) else f"ERREUR (attendu {expected:.9g})"
            print(f"{a:g} {op} {b:g} = {result:.9g}  [{float_to_bits(result):08X}]  {status}")
        if not loop:
            break
        time.sleep(0.5)
