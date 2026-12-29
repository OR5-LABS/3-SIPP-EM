# Verification & Test Report — 3-SIPP-EM

**Core Identity:** 3-SIPP-EM — Edge AI & Dot-Product Accelerated RV32IMAC Processor Core  
**Target Architecture:** `RV32IMAC + Zicsr` (Machine-mode only) + custom-0 int8/int16 dot-product and 4x4 matrix-tile ML instructions  
**Pipeline Microarchitecture:** 3-stage single-issue in-order pipeline: F (fetch, branch prediction), X (decode, registers, ALU, branches, memory address), W (load data, multiply sum, custom units, writeback)  
**Target FPGA Platform:** Digilent Arty A7-100T (`xc7a100tcsg324-1`)  
**Verification References:** `riscv-tests` (`d11abcf`), RISC-V certification tests (`riscv-arch-test` `ff048d2`, Sail 0.17.1), random programs compared with Spike (`7d673bd`), and an RVFI trace monitor  
**Verification Harness:** Automated regression via `./run_tests.sh` (tracked in `tests/expected.txt`)  
**Status:** RTL commit `65ca4b4` passes all regression scripts, 145 of 145 applicable certification tests, a comparison of 28 million instructions with Spike and 76 of 78 upstream `riscv-tests` in simulation (the others need features this core does not have, see section 3), and CoreMark and Dhrystone on the board at 110 MHz.  

---

## Test Summary

Every test run on the present core, RTL commit `65ca4b4`, where no other commit is named. "Formal" means that the checked property holds for every program and memory content, up to the stated number of cycles, or without limit where it says proven.

| Test | Method | Result | Record |
| :--- | :--- | :--- | :--- |
| **Default configuration** |  |  |  |
| Smoke, debug, directed, matrix, trace and negative-control scripts (`run_tests.sh`) | simulation | 6 of 6 |  |
| RISC-V architecture tests, `riscv-arch-test` `ff048d2`, Sail 0.17.1 | simulation | 145 of 145 | [verification_65ca4b4.txt](verif/results/verification_65ca4b4.txt) |
| Upstream `riscv-tests` `d11abcf` | simulation | 76 of 78 |  |
| Random programs against Spike, custom instructions against a separate model | simulation | 12,500,000 instructions, 0 differences | [verification_65ca4b4.txt](verif/results/verification_65ca4b4.txt) |
| Debug halts at random moments, 200 patterns | simulation | 28,045 halts, 0 failures |  |
| Both decoding errors of the previous release, planted one at a time | simulation | found by the comparison with Spike and by `undef_system`, `undef_rvc` |  |
| int8 32x32 matrix product with `PDOTA`, `POPA` and plain RV32IM code | simulation | same result; 21,977, 15,934 and 153,934 cycles |  |
| `riscv-formal`: consistency, instructions, `liveness` | formal | 78 of 78 within 10 cycles (24 for `liveness`) | [formal_65ca4b4.txt](verif/results/formal_65ca4b4.txt) |
| Planted bug, same formal check (commit `ea5b8c7`) | formal | found; the unmodified core passes | |
| CoreMark and Dhrystone at 110 MHz | board | validated | [results](fpga/arty_bench/results/) |
| **Compact configuration** |  |  |  |
| RISC-V architecture tests | simulation | 145 of 145 |  |
| Random programs against Spike | simulation | 12,500,000 instructions, 0 differences | [verification_65ca4b4.txt](verif/results/verification_65ca4b4.txt) |
| Debug halts at random moments, 200 patterns | simulation | 28,045 halts, 0 failures |  |
| Random programs against Spike with a target buffer of 8 entries and 2-bit tags, default configuration | simulation | 3,000,000 instructions, 0 differences | [verification_65ca4b4.txt](verif/results/verification_65ca4b4.txt) |
| Upstream `riscv-tests` | simulation | 76 of 78 |  |
| Divider unit against C arithmetic (unit unchanged since commit `3cdbb26`) | simulation | 4,000,676 divides, 0 wrong |  |
| Default configuration unchanged by the compact option, at commit `3cdbb26` | netlist comparison | 2,807 end points, 0 different |  |
| `riscv-formal`: consistency, instructions, `liveness` | formal | 78 of 78 within 10 cycles (24 for `liveness`); divides also at 13: 4 of 4 | [formal_compact_65ca4b4.txt](verif/results/formal_compact_65ca4b4.txt) |
| Shared atomic comparator, DSP dot products, matrix accumulator (units unchanged since) | formal | proven for any number of cycles | [formal_compact_units.txt](verif/results/formal_compact_units.txt) |
| Matrix benchmark | simulation | same result and cycle counts as the default |  |
| CoreMark and Dhrystone at 110 MHz | board | validated | [compact](fpga/arty_bench/results/compact/) |

---

## 1. Testing Requirements & Verification Methodology

| Verification Domain | Testing Requirement | Methodology / Tool | Pass / Fail Criteria | Verification Status |
| :--- | :--- | :--- | :--- | :---: |
| **Microarchitecture** | Exact instruction decode and execution without illegal traps on valid instructions; trap `mcause=2` on unsupported opcodes. | Verilator RTL simulation | Self-checking programs end with their PASS verdict. | **PASS** |
| **Instruction Latency** | Cycle counts as listed in section 5. | Derived from the RTL and simulated benchmark cycle counts | n/a | **DOCUMENTED** |
| **Architectural Compliance** | Compliance with the ratified RISC-V specifications. | Upstream `riscv-tests` and the current RISC-V certification tests | Every executed test passes against the upstream reference signature (arch-test) or writes `1` to `tohost` (riscv-tests); skips and failures are listed in §3. | **PASS** |
| **Random Co-Simulation** | Same instruction stream, register writes and stores as an independent instruction-set model. | Random programs on the RTL and on Spike at the same time, including traps, undefined codes, self-modifying code with `FENCE.I`, and the custom instructions: [verif/spike/](verif/spike/) | No difference over at least 12 million instructions | **PASS** |
| **RVFI Trace Check** | Step-by-step verification of architectural register and PC updates upon retirement. | RISC-V Formal Interface (RVFI) trace monitor (simulation) | Continuous assertion over the RVFI retirement trace during simulation. Formal checks are run separately. | **PASS** |
| **In-System Run-Control** | Stop and continue without losing or repeating an instruction; access registers while halted. | `run_debug.sh`; `run_directed.sh` (halts at random moments); random co-simulation with halts | Halt, resume, GPR and `dpc` access. Not implemented: JTAG, single-step, memory access, OpenOCD/GDB. | **PASS** |
| **Negative Controls & Fault Injection** | A test that is made to fail on purpose must be reported as a failure. | Directed fault injection testbenches | Each negative control is detected (skipped debug write, corrupted golden element, broken trace order). | **PASS** |
| **FPGA Resource Characterization** | Logic utilization within platform resource budget on Xilinx Artix-7 100T. | Vivado / synthesis characterization | Synthesis utilization (LUT, FF, DSP, BRAM) fits the target device. | **PASS** |

---

## 2. Automated Regression Test Targets (`tests/expected.txt`)

The core repository includes an automated regression harness (`./run_tests.sh`) that compiles all testbenches, runs full simulation passes, and validates exit codes and PASS/FAIL verdict lines against `tests/expected.txt`:

| Test Target / Script | Testing Requirement | What It Tests | Observed Result / Values | Exit Code | Status |
| :--- | :--- | :--- | :--- | :---: | :---: |
| `build.sh` | **Core RTL Bring-Up & Smoke Assembly** | Executes bring-up program exercising ALU, control flow, register file access, memory transactions, and trap handling. | 2 PASS line(s) | `0` | **PASS** |
| `run_debug.sh` | **RISC-V Debug Module Run-Control** | Halt, abstract GPR read/write and resume, with a negative control. | 2 PASS line(s) | `0` | **PASS** |
| `run_matmul.sh` | **Matrix multiply** | 4x4 int8 matrix product with the matrix instructions; all 16 results compared with a stored reference | 2 PASS line(s) | `0` | **PASS** |
| `run_negative.sh` | **Negative controls** | Programs made to fail on purpose must be reported as failures | 1 PASS line(s), 3 negative-control FAIL line(s) caught | `0` | **PASS** |
| `run_rvfi.sh` | **Formal Interface Monitor** | Step-by-step validation of architectural retirement state conforming to the RVFI specification. | 2 PASS line(s) | `0` | **PASS** |
| `run_directed.sh` | **Directed tests** | One program per defect found by random co-simulation, certification or review | 13 PASS line(s) | `0` | **PASS** |

---

## 3. RISC-V ISA and Architecture Test Suites

**Current RTL** (synchronous memory), upstream `riscv-tests` commit `d11abcf` in Verilator: 76 of 78 pass. The other two need features this core does not have: `rv32mi/breakpoint` (trigger CSRs) and `rv32mi/pmpaddr` (it assumes PMP). `rv32mi/csr`, `rv32mi/instret_overflow` and `rv32mi/zicntr`, skipped for the previous RTL, now pass.

### Bounded formal checks (riscv-formal `c992aa6`)

RTL commit `65ca4b4`: **78 of 78 checks pass** in the default configuration and **78 of 78** in the compact one, no counterexample within 10 cycles from reset (24 for `liveness`), for any program and any memory contents. Details: [formal_65ca4b4.txt](verif/results/formal_65ca4b4.txt), [formal_compact_65ca4b4.txt](verif/results/formal_compact_65ca4b4.txt).

### Certification tests (riscv-arch-test `ff048d2`, Sail 0.17.1)

Current RTL (commit `65ca4b4`), both configurations, simulation: **145 of 145 pass**. The core has no interrupt inputs. The run before it (`634e1eb`, [143 of 145](verif/results/certification_634e1eb.txt)) found `mie` bits that were writable although the interrupts do not exist; they now read 0. All simulation results of this RTL: [verif/results/verification_65ca4b4.txt](verif/results/verification_65ca4b4.txt).

### Decoding errors of the previous release

Up to commit `422b069` the core executed `ECALL`, `EBREAK`, `MRET` and `WFI` with a non-zero `rd` or `rs1` field, and eight of the eleven 16-bit codes of Zcb, which it does not implement. All of them now trap as illegal instructions. `mtval` now holds the code of an illegal 16-bit instruction; it was 0. The directed tests `undef_system` and `undef_rvc` fail on the old RTL and pass on the new one.

---

## 4. Benchmark Characterization & Measured Performance Values

### 1. Measured Benchmarks (FPGA, Arty A7-100T)

Measured on a Digilent Arty A7-100T at 110 MHz (RTL commit `65ca4b4`), code and data in on-chip block RAM, GCC 14.2.0.

| Benchmark | Per MHz | At 110 MHz |
| :--- | :---: | :---: |
| **CoreMark 1.0**, `rv32imac` | **3.592 CoreMark/MHz** | 395.1 CoreMark |
| **CoreMark 1.0**, `rv32im` | **3.735 CoreMark/MHz** | 410.9 CoreMark |
| **Dhrystone 2.1** (1,000,000 runs, no inlining) | **1.725 DMIPS/MHz** | 189.7 DMIPS |

CoreMark ran 5,500 iterations (13.4 s) with the unmodified EEMBC sources. Board output and timing: [fpga/arty_bench/results/](fpga/arty_bench/results/). To reproduce, see [fpga/arty_bench/](fpga/arty_bench/). Scores built with other flags or memory systems are not directly comparable.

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

> Core alone, from the 110 MHz implementation of the benchmark design. RTL commit `65ca4b4`.

Synthesized and characterized with **AMD Vivado** targeting the **Digilent Arty A7-100T** FPGA (`xc7a100tcsg324-1`):

| Resource Metric | Hardware Allocation | Utilization Details | Fits Target |
| :--- | :---: | :--- | :---: |
| **Slice LUTs** | **6,396** | 6,136 Logic, 260 Memory LUTs / LUTRAM | **PASS** |
| **Flip-Flops (Registers)** | **2,568** | Dedicated sequential registers | **PASS** |
| **DSP Slices (DSP48E1)** | **6** | Dedicated DSP hardware multiply/accumulate blocks | **PASS** |
| **Block RAM (BRAM)** | **0** | Embedded Block RAM allocation | **PASS** |
| **Total LUT Utilization** | **10.1%** | Percentage of available Artix-7 100T resources | **PASS** |

---

## 7. Negative Controls

Negative controls confirm that the test harnesses detect bugs and faults rather than passing trivially:

- **Negative Control Verification:** Corrupted `rv32ui/add` test 2 produces tohost=5. All 3 deliberate defect injection controls caught by `run_negative.sh`.

---

## 8. Reproducibility

The regression in section 2 runs from this repository:

```bash
./run_tests.sh
```
The architecture tests, `riscv-tests` and `riscv-formal` come from their own repositories at the commits named above. [fpga/arty_bench/](fpga/arty_bench/) reproduces the board scores.
