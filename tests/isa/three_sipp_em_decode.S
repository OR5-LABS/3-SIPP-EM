# 3-SIPP-EM directed ISA test — illegal-instruction decode and mstatus WARL.
#
# Written in the riscv-tests style (same riscv_test.h / test_macros.h as the
# official suites) for behavior the vendored rv32ui/rv32um/rv32mi sources do not
# reach on this core. Run by ./run_isa.sh as the "local" suite.
#
#   test 2  an illegal 16-bit (RVC) encoding raises illegal instruction, not a
#           silently substituted NOP   (guards rtl/three_sipp_em_core.sv de_ill_c)
#   test 3  SLLI with shamt[5] set is illegal in RV32
#           (the same rule rv32mi/shamt checks; kept here as a local guard)
#   test 4  an OP-opcode R-type with a reserved funct7 is illegal
#   test 5  mstatus.MPP is WARL: this core has machine mode only, so a write of
#           MPP=S must read back as MPP=M

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV32M
RVTEST_CODE_BEGIN

  .align 2
  .option norvc

  # ---- 2: illegal compressed encoding (0x0000 is the reserved RVC form) ----
  li TESTNUM, 2
bad2:
  .word 0
  j fail

  # ---- 3: SLLI a0, a0, 32 — shamt[5] set, illegal in RV32 ----
  li TESTNUM, 3
bad3:
  .word 0x02051513
  j fail

  # ---- 4: R-type with reserved funct7 = 0000010 (add a0, a0, x0 pattern) ----
  li TESTNUM, 4
bad4:
  .word 0x04050533
  j fail

  # ---- 5: mstatus.MPP is WARL -> always M on this machine-mode-only core ----
  li TESTNUM, 5
  li t0, MSTATUS_MPP
  csrc mstatus, t0                       # try to clear MPP
  li t1, (MSTATUS_MPP & -MSTATUS_MPP) * PRV_S
  csrs mstatus, t1                       # try to set MPP = S
  csrr t2, mstatus
  and t2, t2, t0
  li t3, MSTATUS_MPP                     # MPP must still read as M (11)
  bne t2, t3, fail

  TEST_PASSFAIL

  .align 2
  .global mtvec_handler
mtvec_handler:
  # every trap above must be an illegal instruction at the expected PC
  li t1, CAUSE_ILLEGAL_INSTRUCTION
  csrr t0, mcause
  bne t0, t1, fail
  csrr t0, mepc

  li t1, 2
  beq TESTNUM, t1, 2f
  li t1, 3
  beq TESTNUM, t1, 3f
  li t1, 4
  beq TESTNUM, t1, 4f
  j fail

2:
  la t1, bad2
  bne t0, t1, fail
  j resume
3:
  la t1, bad3
  bne t0, t1, fail
  j resume
4:
  la t1, bad4
  bne t0, t1, fail
  j resume

resume:
  # skip the offending word and the "j fail" that follows it
  addi t0, t0, 8
  csrw mepc, t0
  mret

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN

  TEST_DATA

RVTEST_DATA_END
