# 3-SIPP-EM

**RV32IMAC core with int8 and int16 dot-product and matrix instructions**. Part of the OR5 core family.

[![CI](https://github.com/OR5-LABS/3-SIPP-EM/actions/workflows/ci.yml/badge.svg)](https://github.com/OR5-LABS/3-SIPP-EM/actions/workflows/ci.yml)

> **Status:** runs CoreMark and Dhrystone on an Arty A7-100T and passes 145 of 145 applicable RISC-V architecture tests; results are in [tests.md](../tests.md).

## Purpose

The family's core for machine-learning kernels: dot-product and matrix instructions for quantised inference.

| | |
|---|---|
| ISA | RV32IMAC + Zicsr + custom dot-product and matrix instructions |
| Specialty | int8 and int16 dot products, 4x4 matrix accumulator. |
| License | MIT |

## Microarchitecture

- 3-stage in-order pipeline: F, X (decode, register read and execute), W.
- A result register (B) follows W and drives the register-file write, so an instruction retires one cycle after W. ALU results have no use delay (bypassed from W and B); loads and multiplies have one cycle; dot products and `ACCRD` finish in that register and have two cycles of use delay (one into another custom instruction), except into the `rd` operand of a following accumulation, which chains every cycle.
- Branch predictor: 128-entry two-way BTB, 256-entry gshare, 8-entry return stack. A misprediction costs two cycles.
- Divider: two quotient bits per cycle after aligning the dividend, so small quotients finish early.
- Every code that is not an instruction of this core traps, also `ECALL`, `EBREAK`, `MRET` and `WFI` with a non-zero `rd` or `rs1` field and the 16-bit codes of Zcb. `mtval` holds the code.
- Misaligned loads and stores take two memory accesses; misaligned atomics trap.
- CSR instructions take three cycles in X. Counters and trap CSRs are updated one cycle after the instruction leaves X; no instruction can observe the difference.
- Signed dot products: rs1 and rs2 each hold four 8-bit or two 16-bit lanes. `POPA` adds the 16 products of four by four int8 lanes to a 4x4 int32 accumulator. Sums wrap at 32 bits.
- Matrix-multiply test (`run_matmul.sh`).
- `COMPACT=1` builds a smaller version with the same instructions; see `compact.md`.

## Instruction timing

Default configuration. X is the execute stage.

| Instruction | Occupies X | Notes |
| :--- | :--- | :--- |
| **Integer ALU, shifts, LUI, AUIPC** | 1 cycle | result bypassed to the next instruction |
| **Branch, JAL, JALR predicted correctly** | 1 cycle | BTB, gshare counters, return stack; steers the fetch without a bubble |
| **Branch, JAL, JALR mispredicted; FENCE.I; trap; MRET** | 3 cycles | resolved in X, applied from a register: two bubbles |
| **Load, multiply** | 1 cycle | a dependent instruction right behind it waits one more cycle |
| **Load or store crossing a word** | 2 cycles | second beat from W |
| **LR, SC** | 1 cycle | result available like a load's |
| **AMO** | 3 cycles | read, write, complete |
| **Store** | 1 cycle | address, data and byte enables leave X |
| **Divide, remainder** | up to 20 cycles (design value) | two quotient bits per cycle, dividend aligned to the divisor first |
| **CSR access** | 3 cycles | waits for older instructions, reads, writes |
| **PDOT*, POPA, ACCRD, ACCCLR** | 1 cycle | operands bypassed in W; a dependent instruction right behind waits two more cycles, one if it is a custom instruction, none for the old `rd` of an accumulation |

## Build and test

Requirements: Verilator 5, Python 3, and a RISC-V GCC. Scripts look for `riscv-none-elf-gcc` on `PATH`, or in the directory given by `RISCV_TC`. `riscv64-unknown-elf-gcc` (Ubuntu package `gcc-riscv64-unknown-elf`) is found under its own name too; the board firmware scripts need `riscv-none-elf-gcc`.

```bash
./run_tests.sh             # run every test and compare with tests/expected.txt
./run_tests.sh --baseline  # re-record the baseline after an intended change
```

`run_tests.sh` compares each script's exit code and PASS/FAIL verdict counts with the recorded baseline, because most testbenches end with `$finish` and exit 0 even on failure. Some tests include deliberate negative controls, so a baseline can contain expected FAIL lines.

## Vendored dependencies

- `shared/three_sipp_esr/rtl/` is a copy of an older 3-SIPP-ESR. This core uses its package, register file, CSR file, compressed-instruction expander and immediate generator.
- Common test programs, linker script and `bin2hex.py` of the family are in `shared/sw/`.

## The OR5 family

See [or5.org](https://or5.org) and the other OR5-LABS repositories. Each core has a distinct role; pick the one whose purpose matches your workload.

## License

MIT. See [LICENSE](../LICENSE).
