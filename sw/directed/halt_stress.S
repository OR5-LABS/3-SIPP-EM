# Halting at any moment must neither drop nor repeat an instruction: 200 iterations of an
# atomic increment, a multiply and a counter, checked at the end (tb: halt/resume at random).
    .option norvc
    .section .text.init, "ax"
    .globl _start
_start:
    li   a1, 0x80000100
    sw   x0, 0(a1)
    li   a2, 1
    li   s0, 200
    li   s1, 0
    li   s2, 0
    li   s3, 3
1:  amoadd.w x0, a2, (a1)
    mul  t1, s3, s0
    add  s2, s2, t1
    addi s1, s1, 1
    addi s0, s0, -1
    bnez s0, 1b
    lw   t0, 0(a1)
    li   t1, 200
    li   a0, 2
    bne  t0, t1, 2f            # 2: atomic increments lost or repeated
    li   a0, 3
    bne  s1, t1, 2f            # 3: counter
    li   t1, 60300
    li   a0, 4
    bne  s2, t1, 2f            # 4: 3 * (200 + 199 + ... + 1)
    li   a0, 1
2:  li   t0, 0x20000000
    sw   a0, 0(t0)
3:  j    3b
