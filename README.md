# Prajna

**AI/ML inference core with an int8 dot-product instruction**. Part of the OR5 Labs AstraV core family.

[![CI](https://github.com/OR5-LABS/prajna/actions/workflows/ci.yml/badge.svg)](https://github.com/OR5-LABS/prajna/actions/workflows/ci.yml)

> **Status: research prototype.** It builds, passes its own self-checking simulations and passes the official riscv-tests ISA suites listed under [ISA test results](#isa-test-results). It has not been through RISCOF architectural compliance, formal verification or silicon, and is not yet production-ready.

## Purpose

The family's AI/ML core: fused int8 dot-product instructions for quantised inference kernels.

| | |
|---|---|
| ISA | RV32IMAC + Zicsr + custom dot-product / matrix-tile extension |
| Specialty | int8 dot products for inference. |
| License | MIT |

The ISA row is what the core is tested against: the official riscv-tests
`rv32ui`, `rv32um`, `rv32ua`, `rv32uc` and `rv32mi` suites all run on the core
itself (see [ISA test results](#isa-test-results)). `misa` reports the same set
(I, M, A, C plus X for the custom opcode).

## Microarchitecture

- 3-stage in-order pipeline: IF, DE (decode, register read and execute), WB.
- Fused signed dot product: rs1 and rs2 each pack four signed 8-bit lanes.
- Widened int16 path (`PDOT16` / `PDOT16A`) and a 4x4 int32 matrix-tile accumulator with an outer-product-accumulate instruction (`POPA` / `ACCRD` / `ACCCLR`).
- RV32C fetch with a two-beat buffer for a 32-bit instruction that straddles a word boundary.
- Hardware misaligned load/store: a boundary-crossing access is split into two bus beats rather than trapping.
- Machine-mode Zicsr and traps: CSRRW/S/C (and the immediate forms) against the shared `gandiva_csr` M-mode register file; illegal instruction, `ECALL` and `EBREAK` vector to `mtvec` with `mepc` / `mcause` / `mtval` set, and `MRET` returns to `mepc`.
- Matrix-multiply test (`run_matmul.sh`), RVFI retirement port (`run_rvfi.sh`) and an in-core RISC-V Debug Module (`run_debug.sh`).

Address map of `rtl/prajna_soc.sv`: IMEM at `0x0000_0000`, tohost at
`0x2000_0000`, DRAM at `0x8000_0000`.

## Build and test

Requirements: Icarus Verilog 12, Python 3, and a RISC-V GCC. Scripts look for `riscv-none-elf-gcc` on `PATH`, or in the directory given by `RISCV_TC`. On Ubuntu, `gcc-riscv64-unknown-elf` works once aliased to the `riscv-none-elf-` prefix (see `.github/workflows/ci.yml`).

```bash
./run_tests.sh             # run every test and compare with tests/expected.txt
./run_tests.sh --baseline  # re-record the baseline after an intended change
./run_isa.sh               # just the official riscv-tests ISA suites
./run_isa.sh rv32ui local  # selected suites
```

`run_tests.sh` compares each script's exit code and PASS/FAIL verdict counts with the recorded baseline. Every test script also fails (non-zero exit) on its own when its testbench reports FAIL, TIMEOUT or no PASS verdict, or when the design does not compile — the shared checks live in `tests/verdict.sh`. `run_debug.sh`, `run_matmul.sh` and `run_rvfi.sh` take a `neg` argument that injects a known defect; `run_negative.sh` runs all three and fails if any injected defect stops being detected.

## Test status

Recorded in an Ubuntu 24.04 container (Icarus Verilog 12, GCC 13.2 for RISC-V) on 20 September 2026 with `./run_tests.sh`.

| Script | Exit | PASS lines | FAIL lines | What it covers |
|---|---|---|---|---|
| `build.sh` | 0 | 2 | 0 | AI/ML smoke program (PDOT / PDOTA / PDOT16 / PDOT16A) |
| `run_debug.sh` | 0 | 2 | 0 | Debug Module: halt, abstract GPR read/write, resume |
| `run_isa.sh` | 0 | 73 | 0 | official riscv-tests, see below |
| `run_matmul.sh` | 0 | 2 | 0 | 4x4 int8 matrix tile against a Python golden |
| `run_negative.sh` | 0 | 1 | 3 | all three negative controls still detect their defect |
| `run_rvfi.sh` | 0 | 2 | 0 | RVFI retirement invariants over the smoke program |

The FAIL-line count for `run_negative.sh` is the three `... detected: 'DEBUG: FAIL'`-style confirmation lines it prints; the script itself exits 0.

## ISA test results

`./run_isa.sh` builds the unmodified riscv-tests sources vendored in
`third_party/compliance/riscv-tests` against a Prajna-adapted "p" environment
(`third_party/compliance/env_p`) and runs each image on `tb/tb_prajna_isa.sv`,
which wraps the unmodified `rtl/prajna_core.sv` in a unified 64 KB RAM at
`0x8000_0000`. The unified RAM is needed because the riscv-tests images mix code
and data in one region while `prajna_soc` has split IMEM and DRAM.

**73 passed, 0 failed, 5 skipped of 78.**

| Suite | Passed | Skipped | Notes |
|---|---|---|---|
| `rv32ui` | 42 | 0 | includes `fence_i`, `ma_data`, `ld_st`, `st_ld` |
| `rv32um` | 8 | 0 | |
| `rv32ua` | 10 | 0 | LR.W / SC.W / all nine AMO.W |
| `rv32uc` | 1 | 0 | `rvc` |
| `rv32mi` | 11 | 5 | see the skip list below |
| `local` | 1 | 0 | `tests/isa/prajna_decode.S`, this repo's directed decode test |

Skipped, each with the reason `run_isa.sh` prints:

| Test | Reason |
|---|---|
| `rv32mi/breakpoint` | needs the Sdtrig trigger CSRs (`tselect`/`tdata1`/`tdata2`); Prajna's debug module has no hardware triggers |
| `rv32mi/csr` | needs User mode (`mstatus.MPP=U`, `mret` to U, U-mode CSR access traps); Prajna is machine-mode only |
| `rv32mi/instret_overflow` | writes `minstret` and requires the exact architectural retire count; `gandiva_csr`'s `minstret` is not software-writable |
| `rv32mi/pmpaddr` | needs PMP; `prajna_core` instantiates `gandiva_csr` with `PMP_REGIONS=0` |
| `rv32mi/zicntr` | needs the Zicntr user counters `cycle`/`time`/`instret` (0xC00-0xC02); Prajna implements only machine-mode `mcycle`/`minstret` |

`run_isa.sh` ends with a negative control: it rebuilds `rv32ui/add` with test 2's
expected sum corrupted and requires the core to report testnum 2 failing, so a
harness that fell straight through to `RVTEST_PASS` would be caught.

## Known limitations

- Machine mode only: no User or Supervisor mode, no PMP, no virtual memory.
- No interrupts: `gandiva_csr`'s interrupt inputs are tied off, so `mip` is always 0 and `mie` has no effect.
- No hardware debug triggers (Sdtrig) and no Zicntr user-mode counters.
- A CSR access to an address the core does not implement is ignored (reads 0) instead of raising an illegal-instruction exception.
- Integer (int8 / int16 / int32) arithmetic only; no floating point.
- No RISCOF architectural compliance results, riscv-formal proofs, coverage data, FPGA timing closure or ASIC results are published yet. The riscv-tests results above are simulation results from `run_isa.sh`, not a RISCOF run.

## Vendored dependencies

- Shared datapath and CSR leaf cells from the AstraV-era Gandiva (ALU, multiply/divide, register file, immediate generator, RVC decoder, M-mode CSR file and related packages) are vendored in `shared/gandiva/rtl/`. They are an older snapshot and are **not** kept in sync with [OR5-LABS/gandiva](https://github.com/OR5-LABS/gandiva).
- Common test programs, linker script and `bin2hex.py` from the AstraV tree are vendored in `shared/sw/`.
- Official riscv-tests ISA sources (BSD 3-clause) and a Prajna-adapted "p" environment are vendored in `third_party/compliance/` — see [`third_party/compliance/README.md`](third_party/compliance/README.md) and the upstream [`LICENSE`](third_party/compliance/riscv-tests/LICENSE).

## Design notes

The original author notes are in [`docs/design-notes.md`](docs/design-notes.md). They have not been re-verified; where they disagree with this README, this README and the tests are authoritative.

## The AstraV family

See [or5.org](https://or5.org) and the other OR5-LABS repositories. Each core has a distinct role; pick the one whose purpose matches your workload.

## License

MIT. See [LICENSE](LICENSE).
