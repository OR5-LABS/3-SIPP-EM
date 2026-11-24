# Test Results

Full pass/fail results for all verification suites. Recorded against **Verilator 5.020** and **RISC-V GCC 13.2**. The regression output is also captured in `tests/expected.txt` and checked by `./run_tests.sh`.

---

## Simulation & RTL Tests

| Test | What it checks | Result |
| :--- | :--- | :---: |
| `build.sh` | AI/ML smoke test: integer execution, CSRs, custom dot-product MAC instructions (`PDOT`/`PDOTA`/`PDOT16`/`PDOT16A`) | **PASS** |
| `run_debug.sh` | In-core Debug Module: halt, abstract GPR read/write, resume against counter program, plus negative control | **PASS** |
| `run_rvfi.sh` | RISC-V Formal Interface trace invariants checked over smoke program, plus negative control | **PASS** |
| `run_matmul.sh` | 4x4 matrix-tile outer-product accumulate engine (`POPA`/`ACCRD`/`ACCCLR`) against Python golden, plus negative control | **PASS** |
| `run_negative.sh` | Meta-test executing all three deliberate negative controls; verifies each defect is reliably caught | **3/3 PASS** |
| `run_isa.sh` | Official riscv-tests ISA suites for RV32IMAC+Zicsr, plus local decode test and negative control | **73/78 PASS (5 skipped)** |

---

## RISC-V Architectural Compliance (ISA Suites)

Run with `make isa` or `./run_isa.sh`. Uses official upstream `riscv-tests` sources adapted to the 3-SIPP-EM unified memory harness (`0x8000_0000`).

| Suite | Scope | Tests | Result |
| :--- | :--- | :---: | :---: |
| **rv32ui** | Base integer instruction suite (includes `fence_i`, `ma_data`, `ld_st`, `st_ld`) | 42 | **42/42 PASS** |
| **rv32um** | Hardware multiplication & division suite | 8 | **8/8 PASS** |
| **rv32ua** | Atomic memory operations (`LR.W`, `SC.W`, all 9 AMOs) | 10 | **10/10 PASS** |
| **rv32uc** | Compressed instruction suite (`rvc`) | 1 | **1/1 PASS** |
| **rv32mi** | Machine-mode privileged and CSR suite | 16 | **11/16 PASS** (5 skipped) |
| **local** | Directed custom decode test (`tests/isa/three_sipp_em_decode.S`) | 1 | **1/1 PASS** |
| **Total** | | **78** | **73 PASS, 5 SKIPPED (0 FAIL)** |

### Skipped Tests & Architectural Reasons

| Test | Architectural Reason |
| :--- | :--- |
| `rv32mi/breakpoint` | Requires Sdtrig trigger CSRs; 3-SIPP-EM debug module implements no hardware triggers |
| `rv32mi/pmpaddr` | Requires PMP; 3-SIPP-EM instantiates `three_sipp_esr_csr` with `PMP_REGIONS=0` |
| `rv32mi/csr` | Requires User-mode traps and delegation; 3-SIPP-EM is machine-mode only |
| `rv32mi/zicntr` | Requires user-mode counters `cycle`/`time`/`instret`; 3-SIPP-EM implements machine-mode `mcycle`/`minstret` |
| `rv32mi/instret_overflow` | Requires software-writable `minstret`; `three_sipp_esr_csr`'s `minstret` is read-only |

### Negative Control Verification

`run_isa.sh` rebuilds `rv32ui/add` with test 2's expected sum corrupted:
- Injected defect: test 2 expected sum corrupted (`0 + 0 = 1`).
- Verification: core halts and reports `ISA: FAIL (testnum 2)`.

---

## Benchmark Results

Measured in Verilator simulation at a 100 MHz equivalent clock.

### CoreMark

| Metric | Value |
| :--- | :--- |
| Iterations run | 10 |
| Cycles per iteration | 463,080 |
| Iterations/sec (at 100 MHz) | 215 |
| **CoreMark/MHz** | **2.15** |

### Dhrystone 2.1

| Metric | Value |
| :--- | :--- |
| Iterations run | 1,000 |
| Cycles per iteration | 753 |
| Dhrystones/sec (at 50 MHz) | 69,058 |
| DMIPS (at 50 MHz) | 39.30 |
| **DMIPS/MHz** | **0.785** |
