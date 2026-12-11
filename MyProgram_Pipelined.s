/************* CODE SECTION *************/
@ FPU v2 driver: batch mode (single-op or mixed-op), FIFOs in fpumem
.text
.balign 4
.global main

@ SPI (from the Pi):
@   0x400 : header  [3:0] N (>= 1), [4] mode (0 single-op, 1 mixed-op)
@   single-op : 0x404 op, then A_k = 0x408 + 8k, B_k = 0x40C + 8k   (N <= 7 because SPI has only 16 registers, op takes 1, header take 1, 16-2 = 14 and A,B takes 2 so max 14/2 = 7 registers for the operands)
@   mixed-op  : op_k = 0x404 + 12k, A_k = 0x408 + 12k, B_k = 0x40C + 12k  (N <= 5 , each operation requires 3 registers, header takes 1 -> 15/3 = 5)
@ SPI (to the Pi): result k at 0x400 + 4k
@ FPU:
@   0x700 A, 0x704 B (write = push), 0x708 CONFIG [2:1] op
@   0x70C RESULT (read = head, write = pop), 0x714 OUT_COUNT
@ 0x600 : IRQ to the Pi

main:
	SUB  R0, R15, R15	@ R0 = 0
	LDR  R10, [R0, #0x400]	@ header
	AND  R7, R10, #0x0F	@ R7 = N
	ADD  R8, R0, #0		@ R8 = offset in SPI
	ADD  R9, R7, #0		@ R9 = operations left to push
	ANDS R11, R10, #0x10	@ mode bit -> Z = 1 if single-op
	BNE  PushM

Single:				@ one op for the whole batch
	LDR  R3, [R0, #0x404]	@ op (index 1)
	ADD  R3, R3, R3		@ op << 1
	STR  R3, [R0, #0x708]	@ written once, sticky
PushS:
	LDR  R1, [R8, #0x408]	@ A_k (index 2+2k)
	LDR  R2, [R8, #0x40C]	@ B_k
	STR  R1, [R0, #0x700]	@ A
	STR  R2, [R0, #0x704]	@ B -> push
	ADD  R8, R8, #8
	SUBS R9, R9, #1
	BNE  PushS
	B    Wait

PushM:				@ mixed-op: one op per entry
	LDR  R3, [R8, #0x404]	@ op_k (index 1+3k)
	LDR  R1, [R8, #0x408]	@ A_k
	LDR  R2, [R8, #0x40C]	@ B_k
	ADD  R3, R3, R3		@ op << 1
	STR  R3, [R0, #0x708]	@ op first
	STR  R1, [R0, #0x700]	@ then A
	STR  R2, [R0, #0x704]	@ B last -> push
	ADD  R8, R8, #12
	SUBS R9, R9, #1
	BNE  PushM

Wait:				@ wait until all N results are in the output FIFO
	LDR  R4, [R0, #0x714]	@ OUT_COUNT
	SUBS R4, R4, R7
	BNE  Wait

	ADD  R8, R0, #0		@ R8 = 4k, results to SPI index k
	ADD  R9, R7, #0		@ R9 = results left to pop
Pop:
	LDR  R5, [R0, #0x70C]	@ read the oldest result
	STR  R0, [R0, #0x70C]	@ ack -> pop (also fills the load-use slot)
	SUBS R9, R9, #1
	STR  R5, [R8, #0x400]	@ result k -> SPI index k
	ADD  R8, R8, #4		@ no S: keeps the flags of SUBS
	BNE  Pop

	ADD  R6, R0, #1
	STR  R6, [R0, #0x600]	@ IRQ = 1: all results are in the SPI
End:
	B    End

.end