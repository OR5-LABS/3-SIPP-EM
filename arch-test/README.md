# 3-SIPP-EM architecture tests

Runs the official RISC-V Architecture Test suite (riscv-arch-test 2.7.4, legacy
framework with in-repo reference signatures) on the RV32IMAC + Zicsr core.

    ./build.sh arch        # or: make arch

The suite is cloned on demand (`git clone --branch 2.7.4`) into the gitignored
`arch-test/riscv-arch-test`; a local checkout can be linked there instead. The
suite, its references and the signature compare are used unmodified. Only the
files in `target/` (model_test.h, link.ld, entry.S), the runner and
`tb/tb_three_sipp_em_arch.sv` are core-specific. The testbench instantiates
`three_sipp_em_core` with one unified 2 MB RAM at address 0 (reset PC 0) and a
tohost register at 0x2000_0000; on the tohost write it dumps the signature.

Suites run: I, M, C, privilege, Zifencei.

Not run:
- A (atomics), B/Zb*: riscv-arch-test 2.7.4 has no such suite (not covered by this suite version).
- F, D, K: not implemented.

Deviation: the core performs misaligned loads and stores in hardware (two-beat
access in the DE stage), so misalign-lw/lh/lhu/sh/sw-01 are compared against the
no-trap signatures in `HW_MISALIGNED_GOLDEN` (run_arch_test.py) instead of
upstream's trap-based references. Use `--no-hw-misaligned` to require traps.

Known failures (RTL, not harness; left failing):
- C/clui-01: `c.lui` with rd=x0 and a nonzero immediate is a HINT and must
  execute as a no-op. `shared/three_sipp_esr/rtl/three_sipp_esr_rvc.sv`
  (`rd_full == 5'd0` branch of the funct3=011 case) flags it as an illegal
  instruction, so the core traps to mtvec (0) and the test loops until timeout.
- privilege/ecall: mtval after ECALL is the PC of the ecall; the privileged
  spec requires 0 (signature word 5: expected 00000000, got 00000194). Set in
  `exc_tval` in `rtl/three_sipp_em_core.sv`.
