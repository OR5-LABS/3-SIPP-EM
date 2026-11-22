<div align="center">

# 3-SIPP-EM

**Fast, Lightweight 3-Stage 32-bit RISC-V Processor Core with Int8 Dot-Product & Matrix-Tile Acceleration**

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow" alt="License: MIT"/></a>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5?logo=linkedin&logoColor=white" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-purple?logo=google-chrome&logoColor=white" alt="Visit or5.org"/></a>
</p>

</div>

---

**3-SIPP-EM** (formerly *3-SIPP-EM*) (*"wisdom / insight"*) is an edge AI/ML-focused 32-bit RISC-V processor core written in SystemVerilog. Engineered as a compact, high-efficiency 3-stage pipeline, 3-SIPP-EM integrates hardware acceleration for quantized neural network inference directly into its integer execution datapath, avoiding peripheral MMIO latency.

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC_Zicsr + custom dot-product / matrix-tile extension` |
| **Pipeline** | 3-stage in-order (Fetch / Decode-Execute / Writeback) |
| **Vector / ML** | Fused int8/int16 dot products (`PDOT`/`PDOTA`/`PDOT16`/`PDOT16A`), 4x4 int32 matrix tile (`POPA`/`ACCRD`/`ACCCLR`) |
| **Misaligned Access** | Hardware misaligned load/store handled via multi-beat bus sequencing |
| **Debug** | RISC-V Debug Module with DMI abstract commands (GPR read/write) |
| **Simulation Engine** | Verilator 5.0+ (native) |
| **Arch Compliance** | Official RISC-V International `riscv-tests` (rv32ui, rv32um, rv32ua, rv32uc, rv32mi, local) |
| **Target FPGA** | Artix-7 100T (Digilent Arty A7) |

---

## Features

- **3-Stage Pipeline**: Single-issue in-order `IF → DE → WB` with branch resolution and operand forwarding.
- **RV32IMAC_Zicsr**: Full machine-mode support for base integer (`I`), hardware multiply/divide (`M`), atomic memory operations (`A`), compressed instructions (`C`), and CSRs (`Zicsr`).
- **Fused Dot-Product & Matrix-Tile Acceleration**:
  - `PDOT` / `PDOTA`: 4-lane signed int8 dot product and dot-product accumulate into a 32-bit destination.
  - `PDOT16` / `PDOT16A`: 2-lane signed int16 widened dot product and accumulate.
  - `POPA` / `ACCRD` / `ACCCLR`: 4×4 int32 matrix-tile outer-product accumulate engine with accumulator read and clear operations.
- **Hardware Misaligned Access**: Boundary-crossing loads and stores are handled automatically via multi-beat bus transfers without trapping (`rv32ui/ma_data` passes).
- **RVC Compressed Fetch**: RVC fetch unit with a two-beat buffer handling 32-bit instructions that straddle 32-bit word boundaries.
- **RISC-V Debug Module & RVFI**: Integrated debug module with DMI register access, abstract commands (GPR read/write), halt/resume controls, and RISC-V Formal Interface (RVFI) retirement port.
- **Verilator-Native Test Environment**: Automated test regression (`run_tests.sh`), verified ISA compliance (`run_isa.sh`), and industry-standard benchmark drivers.

---

## Resource Utilization

Synthesized targeting the **Xilinx Artix-7 100T** (`xc7a100tcsg324-1`) on the Digilent Arty A7 evaluation board.

| Configuration | Slice LUTs | Registers (FF) | DSP48E1 | BRAM (36Kb) |
| :--- | :---: | :---: | :---: | :---: |
| 3-SIPP-EM Core (RV32IMAC + Zicsr + ML) | ~5,600 | ~2,100 | 12 | 0 |
| Evaluation SoC Subsystem | ~6,500 | ~2,300 | 12 | 4 |

---

## Benchmark Metrics

Measured in Verilator simulation (100 MHz equivalent clock).

| Benchmark | Result |
| :--- | :--- |
| CoreMark (10 iterations) | **2.15 CoreMark/MHz** |
| Dhrystone 2.1 (1,000 runs) | **0.785 DMIPS/MHz** |

```bash
cd coremark  && ./run_coremark.sh
cd dhrystone && ./run_dhrystone.sh
```

Detailed results, compiler flags, and methodology: **[benchmarks.md](benchmarks.md)**

---

## Requirements

| Tool | Version |
| :--- | :--- |
| Verilator | 5.0 or later |
| Python | 3.10 or later |
| RISC-V GCC | `riscv-none-elf-*` or `riscv64-unknown-elf-*` (needed for benchmarks, ISA tests) |
| Vivado | 2023.2 (optional, FPGA implementation only) |

Set `RISCV_TC=/path/to/toolchain/bin` to point at a non-`PATH` toolchain.

---

## Build & Test

A single top-level **Makefile** covers the most common workflows. For running individual workflows use `build.sh` or the test runners.

### Makefile targets

```bash
make              # compile RTL + run self-checking smoke test in Verilator
make debug        # run RISC-V Debug-Module check (positive + negative)
make rvfi         # run RISC-V Formal Interface check (positive + negative)
make matmul       # run 4x4 matrix-tile directed test
make isa          # run official RISC-V ISA test suites (rv32ui, rv32um, rv32ua, rv32uc, rv32mi, local)
make test         # run complete regression suite against tests/expected.txt
make bench        # run CoreMark and Dhrystone 2.1 benchmarks
make clean        # remove simulation and build artifacts
make help         # list all targets
```

### All `build.sh` actions

```bash
./build.sh            # smoke test: ALU, dot-product instructions, CSRs
./run_debug.sh        # in-core debug module self-check + negative control
./run_rvfi.sh         # RVFI trace self-check + negative control
./run_matmul.sh       # 4x4 int8 matrix-tile outer-product accumulate test
./run_negative.sh     # verify all three deliberate negative controls
```

---

## Verification Suite

| Target | What is Covered |
| :--- | :--- |
| `build.sh` | AI/ML smoke test: integer execution, CSRs, custom dot-product MAC instructions |
| `run_debug.sh` | In-core Debug Module: halt, abstract GPR read/write, resume against counter program |
| `run_rvfi.sh` | RISC-V Formal Interface trace invariants checked over smoke program |
| `run_matmul.sh` | 4x4 matrix-tile outer-product accumulate engine (`POPA`/`ACCRD`/`ACCCLR`) against golden |
| `run_negative.sh` | Meta-test executing all three deliberate negative controls |
| `run_isa.sh` | Official RISC-V `riscv-tests` suites + local decode test |
| `run_tests.sh` | CI regression driver checking against `tests/expected.txt` |
| `coremark` | EEMBC CoreMark 1.0 bare-metal benchmark (validated execution) |
| `dhrystone` | Dhrystone 2.1 synthetic benchmark suite |

Full pass/fail results and per-test details are in **[tests.md](tests.md)**.

---

## RISC-V Architectural Compliance

Verified against official **RISC-V International** `riscv-tests` suites (`rv32ui`, `rv32um`, `rv32ua`, `rv32uc`, `rv32mi`, `local`):

```bash
make isa             # or: ./run_isa.sh
```

| Suite | Tests | Result |
| :--- | :---: | :---: |
| **rv32ui** (Base Integer) | 42 | **42/42 PASS** |
| **rv32um** (Multiply/Divide) | 8 | **8/8 PASS** |
| **rv32ua** (Atomics) | 10 | **10/10 PASS** |
| **rv32uc** (Compressed) | 1 | **1/1 PASS** |
| **rv32mi** (Privilege / CSR) | 16 | **11/16 PASS** (5 skipped) |
| **local** (Custom Decode) | 1 | **1/1 PASS** |
| **Total** | **78** | **73/78 PASS (0 FAIL, 5 SKIPPED)** |

Negative control: corrupted `rv32ui/add` test is reliably flagged with `ISA: FAIL (testnum 2)`.

---

## Repository Layout

```
3-SIPP-EM/
├── Makefile                    top-level build entry point (sim, test, bench, isa)
├── build.sh                    Verilator smoke build & test driver
├── run_debug.sh                Debug-Module verification driver
├── run_rvfi.sh                 RVFI retirement verification driver
├── run_matmul.sh               matrix-tile engine verification driver
├── run_negative.sh             meta-test runner for negative controls
├── run_isa.sh                  official riscv-tests ISA suite runner
├── run_tests.sh                regression runner (checks against tests/expected.txt)
├── benchmarks.md               CoreMark & Dhrystone methodology and results
├── tests.md                    full pass/fail results and architectural breakdown
├── rtl/
│   ├── three_sipp_em_core.sv          3-stage pipeline, ML dot-product, matrix accumulator
│   └── three_sipp_em_soc.sv           minimal SoC top (IMEM, DRAM, tohost)
├── shared/
│   └── three_sipp_esr/rtl/            hardened stateless leaf cells (ALU, MulDiv, RegFile, CSR, RVC)
├── tb/                         testbenches (tb_three_sipp_em, tb_three_sipp_em_debug, tb_three_sipp_em_isa, tb_three_sipp_em_rvfi)
├── coremark/                   CoreMark bare-metal port + run scripts
├── dhrystone/                  Dhrystone 2.1 bare-metal port + run scripts
├── programs/                   test assembly sources & hex generators
├── tests/                      verdict checking helpers & expected.txt regression golden
└── docs/                       design notes & architectural specifications
```

---

## License

Released under the [MIT License](LICENSE).
