"""FPU accelerator on the DE0-Nano, driven from the Raspberry Pi (batch protocol).

The Pi holds the ARM in reset, writes a batch of operations into the SPI registers,
releases the reset, waits for the IRQ line, then reads the results back over SPI.

SPI registers seen by the ARM program (MyProgram_Pipelined.s):
  index 0          : header  [3:0] N (number of operations), [4] mode
  single-op mode   : index 1 = op, then A_k = index 2+2k, B_k = index 3+2k   (N <= 7)
  mixed-op mode    : op_k = index 1+3k, A_k = index 2+3k, B_k = index 3+3k    (N <= 5)
  results          : result_k = index k (ARM -> Pi side)

Usage:
  python3 fpu.py 1.5 '*' 2.25
  python3 fpu.py 1.5 + 2.25  10 / 4  -3 '*' 0.5     (several operations in one batch)
  python3 fpu.py 1.5 + 2.25  10 / 4 --loop          (repeat forever, handy while arming Signal Tap)
"""
import math
import struct
import sys
import time

import RPi.GPIO as GPIO
import spidev

RESET_PIN = 19               # BCM19 -> GPIO_0_PI[1]: ARM reset (1 = held in reset)
IRQ_PIN = 17                 # BCM17 <- GPIO_0_PI[21]: set by the ARM when all results are ready
OPS = {"+": 0, "-": 1, "*": 2, "/": 3}
MAX_SINGLE = 7               # 16 SPI registers: header + op + 2 per operation
MAX_MIXED = 5                # header + 3 per operation

spi = spidev.SpiDev()
spi.open(0, 0)
spi.max_speed_hz = 5000000

GPIO.setmode(GPIO.BCM)
GPIO.setwarnings(False)
GPIO.setup(RESET_PIN, GPIO.OUT, initial=GPIO.HIGH)
GPIO.setup(IRQ_PIN, GPIO.IN, pull_up_down=GPIO.PUD_DOWN)


def float_to_bits(x):
    return struct.unpack(">I", struct.pack(">f", x))[0]


def bits_to_float(b):
    return struct.unpack(">f", struct.pack(">I", b))[0]


def float32(x):
    return bits_to_float(float_to_bits(x))


def spi_write(index, value):
    spi.xfer2([0x80 | index] + list(value.to_bytes(4, "big")))


def spi_read(index):
    return int.from_bytes(spi.xfer2([index, 0, 0, 0, 0])[1:], "big")


def run_batch(batch):
    """Send one batch [(a, op, b), ...] to the FPGA and return the list of results."""
    n = len(batch)
    single = len({op for _, op, _ in batch}) == 1

    GPIO.output(RESET_PIN, GPIO.HIGH)               # ARM held in reset (this also clears the IRQ)
    if single:
        spi_write(0, n)                             # header: N, mode 0
        spi_write(1, OPS[batch[0][1]])
        for k, (a, _, b) in enumerate(batch):
            spi_write(2 + 2 * k, float_to_bits(a))
            spi_write(3 + 2 * k, float_to_bits(b))
    else:
        spi_write(0, 0x10 | n)                      # header: N, mode 1
        for k, (a, op, b) in enumerate(batch):
            spi_write(1 + 3 * k, OPS[op])
            spi_write(2 + 3 * k, float_to_bits(a))
            spi_write(3 + 3 * k, float_to_bits(b))
    GPIO.output(RESET_PIN, GPIO.LOW)                # the ARM program starts

    start = time.time()
    while not GPIO.input(IRQ_PIN):                  # IRQ stays at 1 until the next reset
        if time.time() - start > 1:
            raise TimeoutError("le FPGA ne repond pas (pas d'IRQ)")
    return [bits_to_float(spi_read(k)) for k in range(n)]


def compute(operations):
    """Split the operations into batches that fit in the SPI registers, run them all."""
    results = []
    i = 0
    while i < len(operations):
        # longest run with the same op goes in single-op mode, otherwise mixed-op mode
        j = i
        while j < len(operations) and j - i < MAX_SINGLE and operations[j][1] == operations[i][1]:
            j += 1
        if j - i == 1:
            j = min(i + MAX_MIXED, len(operations))
        results += run_batch(operations[i:j])
        i = j
    return results


def reference(a, op, b):
    """Expected float32 result, computed in Python (IEEE-754 rules for / 0)."""
    a32, b32 = float32(a), float32(b)
    if op == "+":
        return float32(a32 + b32)
    if op == "-":
        return float32(a32 - b32)
    if op == "*":
        return float32(a32 * b32)
    if b32 == 0:
        if a32 == 0 or math.isnan(a32):
            return math.nan
        return math.copysign(math.inf, a32) * math.copysign(1, b32)
    return float32(a32 / b32)


def same(x, y):
    return (math.isnan(x) and math.isnan(y)) or float_to_bits(x) == float_to_bits(y)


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
