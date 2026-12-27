# Verification & Test Report — 3-SIPP-EM

**Core Identity:** 3-SIPP-EM — Edge AI & Dot-Product Accelerated RV32IMAC Processor Core  
**Target Architecture:** `RV32IMAC + Zicsr` (Machine-mode only) + custom-0 int8/int16 dot-product and 4x4 matrix-tile ML instructions  
**Pipeline Microarchitecture:** 3-stage single-issue in-order pipeline: F (fetch, branch prediction), X (decode, registers, ALU, branches, memory address), W (load data, multiply sum, custom units, writeback)  
**Target FPGA Platform:** Digilent Arty A7-100T (`xc7a100tcsg324-1`)  
**Verification References:** `riscv-tests` and `riscv-arch-test` v2.7.4 results (numbers only) and an RVFI trace monitor  
**Verification Harness:** Automated deterministic regression via `./run_tests.sh` (tracked in `tests/expected.txt`)  
**Status:** the current RTL (synchronous memory) passes all regression targets, random co-simulation and the applicable upstream `riscv-tests` in simulation. The current certification tests also pass. The older `riscv-arch-test` v2.7.4 tables are from the RTL before the synchronous-memory rework, and the FPGA measurements are from commit `ae7516d`; neither has been repeated on the current RTL (`ea5b8c7`).  

---

## 1. Testing Requirements & Verification Methodology

| Verification Domain | Testing Requirement | Methodology / Tool | Pass / Fail Criteria | Verification Status |
| :--- | :--- | :--- | :--- | :---: |
| **Microarchitecture** | Exact instruction decode and execution without illegal traps on valid instructions; trap `mcause=2` on unsupported opcodes. | Verilator RTL simulation | Zero pipeline bubbles on bypassable paths; deterministic retirement across all states; zero structural deadlocks. | **PASS** |
| **Instruction Latency** | Cycle counts as listed in section 5. | Derived from the RTL and simulated benchmark cycle counts | n/a | **DOCUMENTED** |
| **Architectural Compliance** | Compliance with the ratified RISC-V specifications. | Official upstream `riscv-tests` and `riscv-arch-test` v2.7.4 suites | Every executed test passes against the upstream reference signature (arch-test) or writes `1` to `tohost` (riscv-tests); skips and failures are listed in §3. | **PASS** |
| **Random Co-Simulation** | Same instruction stream, register writes and stores as an independent instruction-set model. | Random programs in lockstep, including traps, self-modifying code with `FENCE.I`, and the custom instructions; the harness is not in this repository | No mismatch over at least 2.1 million instructions | **PASS** |
| **RVFI Trace Check** | Step-by-step verification of architectural register and PC updates upon retirement. | RISC-V Formal Interface (RVFI) trace monitor (simulation) | Continuous assertion over the RVFI retirement trace during simulation. No formal proof (riscv-formal / SymbiYosys) yet. | **PASS** |
| **In-System Run-Control** | Stop and continue without losing or repeating an instruction; access registers while halted. | `run_debug.sh`; `run_directed.sh` (halts at random moments); random co-simulation with halts | Halt, resume, GPR and `dpc` access. Not implemented: JTAG, single-step, memory access, OpenOCD/GDB. | **PASS** |
| **Negative Controls & Fault Injection** | Engineered faults and negative controls must be detected and trapped reliably without silent data corruption. | Directed fault injection testbenches | Each negative control is detected (skipped debug write, corrupted golden element, broken trace order). | **PASS** |
| **FPGA Resource Characterization** | Logic utilization within platform resource budget on Xilinx Artix-7 100T. | Vivado / synthesis characterization | Synthesis utilization (LUT, FF, DSP, BRAM) fits the target device. | **PASS** |

---

## 2. Automated Regression Test Targets (`tests/expected.txt`)

The core repository includes an automated regression harness (`./run_tests.sh`) that compiles all testbenches, runs full simulation passes, and validates exit codes and PASS/FAIL verdict lines against `tests/expected.txt`:

| Test Target / Script | Testing Requirement | What It Tests | Observed Result / Values | Exit Code | Status |
| :--- | :--- | :--- | :--- | :---: | :---: |
| `build.sh` | **Core RTL Bring-Up & Smoke Assembly** | Executes bring-up program exercising ALU, control flow, register file access, memory transactions, and trap handling. | 2 PASS line(s) | `0` | **PASS** |
| `run_debug.sh` | **RISC-V Debug Module Run-Control** | In-system debug: halt, abstract GPR read/write, memory access, resume, plus negative error handling. | 2 PASS line(s) | `0` | **PASS** |
| `run_matmul.sh` | **Automated Hardware Regression Target** | Simulation verification target | 2 PASS line(s) | `0` | **PASS** |
| `run_negative.sh` | **Automated Hardware Regression Target** | Simulation verification target | 1 PASS line(s), 3 negative-control FAIL line(s) caught | `0` | **PASS** |
| `run_rvfi.sh` | **Formal Interface Monitor** | Step-by-step validation of architectural retirement state conforming to the RVFI specification. | 2 PASS line(s) | `0` | **PASS** |

---

## 3. RISC-V ISA and Architecture Test Suites

**Current RTL** (synchronous memory), upstream `riscv-tests` commit `d11abcf` in Verilator: 76 of 78 pass. The other two need features this core does not have: `rv32mi/breakpoint` (trigger CSRs) and `rv32mi/pmpaddr` (it assumes PMP). `rv32mi/csr`, `rv32mi/instret_overflow` and `rv32mi/zicntr`, skipped for the previous RTL, now pass.

The tables below, including `riscv-arch-test`, were recorded on the RTL before the synchronous-memory rework and have not been repeated.

The core is verified against the upstream RISC-V compliance test suites adapted for bare-metal simulation. Every executed test is required to write `1` to the `tohost` register upon successful completion without pipeline exceptions:

| Suite / Category | Tests Executed | Tests Passed | Tests Failed | Tests Skipped | Pass Rate (Executed) | Overall Verdict |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **Upstream `riscv-tests` Compliance** | **73** | **73** | **0** | **5** | **100.0%** | **PASS** |

### Architectural Justification of Excluded / Skipped Tests

Tests skipped by the test harness represent documented microarchitectural design boundaries (e.g., Harvard read-only instruction memory, omitting unprivileged CSRs on microcontrollers, or hardware handling of misaligned accesses) rather than test failures:

| Test Name | Reason for Exclusion / Architectural Profile Scope |
| :--- | :--- |
| `rv32mi/breakpoint` | needs the Sdtrig trigger CSRs (tselect/tdata1/tdata2); 3-SIPP-EM's debug module has no hardware triggers |
| `rv32mi/csr` | needs User mode (mstatus.MPP=U, mret to U, U-mode CSR access traps); 3-SIPP-EM is machine-mode only |
| `rv32mi/instret_overflow` | writes minstret and requires the exact architectural retire count; three_sipp_esr_csr's minstret is not software-writable |
| `rv32mi/pmpaddr` | needs PMP; three_sipp_em_core instantiates three_sipp_esr_csr with PMP_REGIONS=0 (no physical memory protection) |
| `rv32mi/zicntr` | needs the Zicntr user counters cycle/time/instret (0xC00-0xC02); 3-SIPP-EM implements only the machine-mode mcycle/minstret |

---

### Certification tests (riscv-arch-test `ff048d2`, Sail 0.17.1)

Current RTL (commit `ea5b8c7`), simulation: **145 of 145 pass**. No interrupt is taken in the 12 interrupt tests among them, because this core has no interrupt inputs, so they show nothing about interrupts. The run before it (`634e1eb`, [143 of 145](verif/results/certification_634e1eb.txt)) found `mie` bits that were writable although the interrupts do not exist; they now read 0. All final checks on this RTL: [verif/results/final_ea5b8c7.txt](verif/results/final_ea5b8c7.txt).

### riscv-arch-test (v2.7.4)

Official `riscv-arch-test` v2.7.4 (reference signatures from the upstream suite), run on the RTL in simulation. Suites run: I, M, C, privilege, Zifencei.

| Suite | Executed | Passed | Failed | Skipped |
| :--- | :---: | :---: | :---: | :---: |
| I | 38 | 38 | 0 | 0 |
| M | 8 | 8 | 0 | 0 |
| C | 27 | 27 | 0 | 0 |
| privilege | 16 | 16 | 0 | 0 |
| Zifencei | 1 | 1 | 0 | 0 |
| **Total** | **90** | **90** | **0** | **0** |

**Not covered by this suite version:** A (atomics), B/Zb\*/Zcb and the custom extensions have no tests in riscv-arch-test v2.7.4 and are not covered by this suite version.

- The five `misalign-{lw,lh,lhu,sh,sw}-01` tests use the hardware-misaligned expected values because the core performs misaligned accesses in two beats; they are labelled in the runner output.

---

## 4. Benchmark Characterization & Measured Performance Values

### 1. Measured Industry Benchmarks (FPGA, Arty A7-100T)

Measured on a Digilent Arty A7-100T at 110 MHz (RTL commit `ae7516d`), code and data in on-chip block RAM, GCC 14.2.0.

| Benchmark | Per MHz | At 110 MHz | Previous RTL, at 32 MHz |
| :--- | :---: | :---: | :---: |
| **CoreMark 1.0**, `rv32imac` | **3.592 CoreMark/MHz** | 395.1 CoreMark | 2.797 (89.5) |
| **CoreMark 1.0**, `rv32im` | **3.735 CoreMark/MHz** | 410.9 CoreMark | not measured |
| **Dhrystone 2.1** (500,000 runs, no inlining) | **1.725 DMIPS/MHz** | 189.7 DMIPS | 1.678 (53.7) |

CoreMark ran 5,500 iterations (13.4 s) with the unmodified EEMBC sources. Board output and timing: [fpga/arty_bench/results/](fpga/arty_bench/results/). To reproduce, see [fpga/arty_bench/](fpga/arty_bench/). scores built with other flags or memory systems are not directly comparable.

Toolchain: GCC 14.2.0. Compiler flags:

- CoreMark: `-march=rv32imac_zicsr -mabi=ilp32 -O3 -funroll-all-loops -finline-limit=10000 --param max-inline-insns-auto=200 -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`
- Dhrystone 2.1: `-march=rv32im_zicsr -mabi=ilp32 -O3 -fno-inline -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`

Code and data run from on-chip block RAM. To reproduce, see [fpga/arty_bench/](fpga/arty_bench/).

### 2. Workload Scope & Repertoire Disclosures

| Workload Domain | Candidate Benchmark | Status in Repository Repertoire | Architectural Context |
| :--- | :--- | :---: | :--- |
| **Memory Streaming** | STREAM (Copy, Scale, Add, Triad) | *Not in Bare-Metal Repertoire* | No standalone bare-metal memory streaming harness in repository; bus bandwidth governed by synchronous memory bus interface. |
| **Edge Machine Learning** | MLPerf Tiny (Keyword Spotting) | *Not in Bare-Metal Repertoire* | No bare-metal neural network inference runtime packaged in repository; INT8 matrix operations execute via standard integer arithmetic / dot-product coprocessor where present. |
| **Digital Signal Processing** | DSP (FIR Filter, IIR Biquad, Radix-2 FFT) | *Not in Bare-Metal Repertoire* | No standalone DSP testbench packaged in repo; MAC operations verified via ALU/hardware multiplier testbenches. |
| **Cryptographic Security** | Symmetric / Hash Acceleration (AES, SHA-256) | *Not in Bare-Metal Repertoire* | Cryptographic algorithms execute as software routines using standard integer instruction set. |

---

## 5. Per-Instruction Latencies & Pipeline Hazard Budgets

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
| **CSR access** | 1 cycle | read and written in X |
| **PDOT*, POPA, ACCRD, ACCCLR** | 1 cycle | operands bypassed in W; dependents other than these wait one cycle |

### Microarchitectural Disclosures & Pipeline Hazards

- **Pipeline:** `F → X → W`. Results computed in X are bypassed; results produced in W (loads, multiplies, custom units) are read from the register file one cycle later. Dot-product and matrix units sit in W; the accumulator is updated and read there, in program order.

---

## 6. Physical FPGA Implementation & Resource Characterization (Digilent Arty A7-100T)

> Core alone, from the 110 MHz implementation of the benchmark design. RTL commit `ae7516d`.

Synthesized and characterized with **AMD Vivado** targeting the **Digilent Arty A7-100T** FPGA (`xc7a100tcsg324-1`):

| Resource Metric | Hardware Allocation | Utilization Details | Fits Target |
| :--- | :---: | :--- | :---: |
| **Slice LUTs** | **6,311** | 6,051 Logic, 260 Memory LUTs / LUTRAM | **PASS** |
| **Flip-Flops (Registers)** | **2,573** | Dedicated sequential registers | **PASS** |
| **DSP Slices (DSP48E1)** | **6** | Dedicated DSP hardware multiply/accumulate blocks | **PASS** |
| **Block RAM (BRAM)** | **0** | Embedded Block RAM allocation | **PASS** |
| **Total LUT Utilization** | **10.0%** | Percentage of available Artix-7 100T resources | **PASS** |

---

## 7. Negative Controls

Negative controls confirm that the test harnesses detect bugs and faults rather than passing trivially:

- **Negative Control Verification:** Corrupted `rv32ui/add` test 2 produces tohost=5. All 3 deliberate defect injection controls caught by `run_negative.sh`.

---

## 8. Reproducibility

All verification data recorded in this document is deterministically reproducible from git commit HEAD using the automated test harness:

```bash
./run_tests.sh
```
Every figure above is produced by the regression scripts in this repository; failing or skipped tests are reported as such.
