"""FPU accelerator on the DE0-Nano, v1 protocol (one operation per reset).

SPI registers seen by the v1 ARM program (rtl v1/MyProgram_Pipelined.s):
  index 0 : A        index 1 : B        index 2 : op (Pi -> ARM) / result (ARM -> Pi)

Usage:
  python3 fpu_v1.py 1.5 + 2.25
  python3 fpu_v1.py 1.5 + 2.25 --loop      (repeat forever, handy while arming Signal Tap)
"""
import sys
import time

import RPi.GPIO as GPIO

from fpu import (IRQ_PIN, OPS, RESET_PIN, bits_to_float, float_to_bits, reference, same,
                 spi_read, spi_write)


def run_one(a, op, b):
    GPIO.output(RESET_PIN, GPIO.HIGH)               # ARM held in reset (this also clears the IRQ)
    spi_write(0, float_to_bits(a))
    spi_write(1, float_to_bits(b))
    spi_write(2, OPS[op])
    GPIO.output(RESET_PIN, GPIO.LOW)                # the ARM program starts

    start = time.time()
    while not GPIO.input(IRQ_PIN):
        if time.time() - start > 1:
            raise TimeoutError("le FPGA ne repond pas (pas d'IRQ)")
    return bits_to_float(spi_read(2))


if __name__ == "__main__":
    args = [x for x in sys.argv[1:] if x != "--loop"]
    loop = "--loop" in sys.argv
    if len(args) != 3 or args[1] not in OPS:
        print(__doc__)
        sys.exit(1)

    a, op, b = float(args[0]), args[1], float(args[2])
    while True:
        result = run_one(a, op, b)
        expected = reference(a, op, b)
        status = "ok" if same(result, expected) else f"ERREUR (attendu {expected:.9g})"
        print(f"{a:g} {op} {b:g} = {result:.9g}  [{float_to_bits(result):08X}]  {status}")
        if not loop:
            break
        time.sleep(0.5)
