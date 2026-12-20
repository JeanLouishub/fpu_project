/************* CODE SECTION *************/
@ FPU accelerator driver for the pipelined ARM
.text   @ the following is executable assembly

@ Ensure code section is 4-byte aligned:
.balign 4

@ main is the entry point and must be global
.global main

@ Address map (R0 = 0 is the base register):
@   0x400 : SPI[0]  A from the Pi          (LDR)
@   0x404 : SPI[1]  B from the Pi          (LDR)
@   0x408 : SPI[2]  op from the Pi (LDR) / result to the Pi (STR)
@   0x500 : LED
@   0x600 : IRQ to the Pi (BCM17)
@   0x700 : FPU A
@   0x704 : FPU B
@   0x708 : FPU config input  [0] start, [2:1] op (00 add, 01 sub, 10 mul)
@   0x70C : FPU result
@   0x710 : FPU config output [0] done, [1] busy

/************* MAIN SECTION *************/

main:
	SUB  R0, R15, R15	@ R0 = 0
	LDR  R1, [R0, #0x400]	@ R1 = A  (SPI index 0)
	LDR  R2, [R0, #0x404]	@ R2 = B  (SPI index 1)
	LDR  R3, [R0, #0x408]	@ R3 = op (SPI index 2)
	STR  R1, [R0, #0x700]	@ FPU.A = A
	STR  R2, [R0, #0x704]	@ FPU.B = B
	ADD  R3, R3, R3		@ R3 = op << 1
	ADD  R3, R3, #1		@ R3 = (op << 1) | start
	STR  R3, [R0, #0x708]	@ launch the computation

Wait:
	LDR  R4, [R0, #0x710]	@ read FPU status
	ANDS R4, R4, #1		@ keep the done bit, Z = 1 if not done
	BEQ  Wait		@ loop until done

	LDR  R5, [R0, #0x70C]	@ R5 = result
	STR  R5, [R0, #0x408]	@ result to the Pi (SPI index 2)
	ADD  R6, R0, #1		@ R6 = 1
	STR  R6, [R0, #0x600]	@ IRQ = 1 : result is ready in the SPI
	STR  R5, [R0, #0x500]	@ display the low byte of the result on the LEDs

End:
	B    End		@ stay here until the next reset

.end     @ end of code
