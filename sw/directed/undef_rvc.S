# 16-bit codes that this core does not have: the eleven codes of Zcb and four reserved ones. Each is
# an illegal instruction with the 16-bit code in mtval, and changes neither registers nor memory.
    .section .text.init, "ax"
    .globl _start
_start:
    la   t0, handler
    csrw mtvec, t0
    li   s0, 0
    li   a0, 0x80000100
    li   a1, 0x1234F6F5
    li   a2, 0x5A5A5A5A
    sw   a2, 0(a0)
    # c.lbu c.lhu c.lh c.sb c.sh, c.zext.b c.sext.b c.zext.h c.sext.h c.not c.mul; then
    # c.addi4spn with 0, c.lui with 0, c.addi16sp with 0, c.lwsp to x0
    .irp code, 0x810c, 0x850c, 0x854c, 0x890c, 0x8d0c, 0x9de1, 0x9de5, 0x9de9, 0x9ded, 0x9df5, 0x9dc9, 0x0004, 0x6581, 0x6101, 0x4002
    li   s1, \code
    li   s2, 0
    .half \code
    li   t0, 1
    bne  s2, t0, fail
    .endr
    li   t0, 15
    bne  s0, t0, fail
    li   t0, 0x1234F6F5
    bne  a1, t0, fail
    lw   t1, 0(a0)
    bne  t1, a2, fail
    li   a0, 1
    j    done
fail:
    li   a0, 2
done:
    li   t6, 0x20000000
    sw   a0, 0(t6)
1:  j    1b
    .align 4
handler:
    csrr t5, mcause
    li   t6, 2
    bne  t5, t6, fail
    csrr t5, mtval
    bne  t5, s1, fail
    addi s0, s0, 1
    addi s2, s2, 1
    csrr t5, mepc
    addi t5, t5, 2
    csrw mepc, t5
    mret
