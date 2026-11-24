<div align="center">

# 3-SIPP-EM

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV32IMAC-green" alt="ISA"/>
  <img src="https://img.shields.io/badge/Extensions-Zicsr%20%2B%20ML-purple" alt="Extensions"/>
  <img src="https://img.shields.io/badge/Architecture-3--Stage%20Pipelined-blue" alt="Architecture"/>
  <img src="https://img.shields.io/badge/License-MIT-green" alt="License"/>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-brightgreen?logo=google-chrome" alt="Visit or5.org"/></a>
</p>

</div>

A fast, lightweight **RV32IMAC** 3-stage pipelined processor core in synthesizable SystemVerilog. Engineered for edge AI and quantized neural network inference, 3-SIPP-EM integrates fused int8/int16 dot-product hardware and a 4×4 int32 matrix-tile accumulator directly into its integer execution datapath, avoiding peripheral MMIO latency while sustaining high IPC.

<!-- Architectural diagram on hold per project roadmap -->

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC_Zicsr` + Custom ML Dot-Product / Matrix-Tile Extensions |
| **Pipeline** | 3-stage in-order (`IF` → `DE` → `WB`) with operand forwarding |
| **Vector / ML** | Fused int8/int16 dot products (`PDOT`/`PDOTA`/`PDOT16`/`PDOT16A`), 4×4 int32 matrix tile (`POPA`/`ACCRD`/`ACCCLR`) |
| **Privilege Modes** | Machine (M) privilege mode |
| **Misaligned Access** | Hardware-resolved unaligned loads and stores via multi-beat bus sequencing |
| **Debug** | RISC-V Debug Module with DMI abstract commands (GPR read/write) |
| **Arch Compliance** | Official RISC-V International `riscv-tests` (73/78 PASS) |
| **Simulation Engine** | Cycle-accurate Verilator 5.0+ |
| **Target FPGA** | AMD Xilinx Artix-7 100T (Digilent Arty A7) |

---

## Features

- **3-Stage In-Order Pipeline:** Low-latency `IF → DE → WB` datapath featuring full operand forwarding and single-cycle branch resolution for high code throughput.
- **RV32IMAC_Zicsr Support:** Complete support for base integer (`I`), hardware multiply/divide (`M`), atomic memory operations (`A`), compressed instructions (`C`), and CSRs (`Zicsr`).
- **Fused Dot-Product & Matrix-Tile Acceleration:**
  - `PDOT` / `PDOTA`: 4-lane signed int8 dot product and dot-product accumulate into a 32-bit destination.
  - `PDOT16` / `PDOT16A`: 2-lane signed int16 widened dot product and accumulate.
  - `POPA` / `ACCRD` / `ACCCLR`: 4×4 int32 matrix-tile outer-product accumulate engine with direct accumulator read and clear operations.
- **Hardware Misaligned Access:** Memory requests crossing word boundaries are handled automatically via multi-beat bus sequencing without trapping (`rv32ui/ma_data` passes).
- **RVC Compressed Fetch:** Combinational 16-bit decompressor with a two-beat buffer handling instructions that straddle 32-bit boundaries.
- **RISC-V Debug Module & RVFI:** Integrated debug module with DMI register access, abstract commands (GPR read/write), halt/resume controls, and RISC-V Formal Interface (RVFI) retirement port.
- **Clean Synthesizable RTL:** Pure SystemVerilog design with no proprietary IP blocks or vendor-locked primitives.

---

## Resource Utilization

Synthesized and implemented with **AMD Vivado** targeting the **Digilent Arty A7-100T** FPGA (`xc7a100tcsg324-1`).

| Component / Target | Slice LUTs | Logic LUTs | Memory LUTs | Registers (FF) | DSP48E1 | Block RAM | LUT Utilization |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **3-SIPP-EM Core (OOC)** | **6,574** | 6,526 | 48 | **2,751** | **14** | **0** | **10.4%** |
## Benchmark Metrics

Measured in cycle-accurate Verilator simulation and bare-metal execution on physical FPGA silicon targeting the **Digilent Arty A7-100T** (`xc7a100tcsg324-1`).

| Benchmark | Simulation (Verilator) | FPGA (Arty A7-100T @ 50 MHz) |
| :--- | :--- | :--- |
| **CoreMark 1.0** (10 iterations) | **2.15 CoreMark/MHz** (463,080 cycles/iter, CRC Validated) | **2.15 CoreMark/MHz** (107.5 CoreMark) |
| **Dhrystone 2.1** (1,000 runs) | **0.785 DMIPS/MHz** (753 cycles/run, 69,058 Dhrystones/sec @ 50 MHz) | **0.785 DMIPS/MHz** (39.30 DMIPS) |

```bash
# Run CoreMark simulation
cd coremark && ./run_coremark_10.sh

# Run Dhrystone simulation
cd dhrystone && ./run_dhrystone.sh

# Build & run benchmarks on physical Arty A7-100T FPGA
cd coremark && ./run_coremark_arty.sh
cd dhrystone && ./run_dhrystone_arty.sh
```

Detailed results, compiler flags, and methodology: **[benchmarks.md](benchmarks.md)**

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.018 or later | Cycle-accurate RTL simulation for benchmarks & verification |
| **Icarus Verilog** | 12.0 or later | Core simulation (`iverilog` / `vvp`) |
| **Python** | 3.10 or later | Test-program builders, co-simulation, report generation |
| **RISC-V GCC** | 13.0 or later (`riscv-none-elf-*` or `riscv64-unknown-elf-*`) | Compiling firmware, test suites, and benchmarks |
| **Vivado** | 2023.2 *(optional)* | FPGA synthesis and implementation for Arty A7 |

Set `RISCV_TC=/path/to/toolchain/bin` to point at a non-`PATH` toolchain.

---

## Build & Test

A single top-level **Makefile** covers standard workflows. For running individual workflows use `build.sh` or the test runners.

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
./run_isa.sh          # official RISC-V ISA compliance test runner
./run_tests.sh        # regression runner against tests/expected.txt
```

### What each test covers

| Test | Target | What it covers |
| :--- | :--- | :--- |
| `build.sh` | AI/ML smoke | Integer execution, CSRs, custom dot-product MAC instructions |
| `run_debug.sh` | Debug Module | In-core Debug Module: halt, abstract GPR read/write, resume |
| `run_rvfi.sh` | RVFI check | RISC-V Formal Interface trace invariants checked over smoke program |
| `run_matmul.sh` | Matrix Engine | 4×4 matrix-tile outer-product accumulate engine (`POPA`/`ACCRD`/`ACCCLR`) |
| `run_negative.sh` | Negative Controls | Meta-test executing three deliberate negative controls |
| `run_isa.sh` | ISA Compliance | Official RISC-V `riscv-tests` suites + local decode test |
| `run_tests.sh` | CI Regression | Full regression battery checked against `tests/expected.txt` |

Full pass/fail results and per-test details are in **[tests.md](tests.md)**.

---

## RISC-V Architectural Compliance

Verified against official **RISC-V International** `riscv-tests` suites (`rv32ui`, `rv32um`, `rv32ua`, `rv32uc`, `rv32mi`, `local`):

### Official Berkeley ISA Tests (`riscv-tests`)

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

## Int8 Dot-Product & Matrix-Tile Acceleration Architecture

All domain-specific ML instructions use the RISC-V custom-0 major opcode (`0x0B`):

| Mnemonic | Operands | Operation | Description |
| :--- | :--- | :--- | :--- |
| `PDOT` | `rd, rs1, rs2` | `rd = Σ (rs1.b[i] * rs2.b[i])` | 4-lane signed int8 dot product into int32 |
| `PDOTA` | `rd, rs1, rs2` | `rd += Σ (rs1.b[i] * rs2.b[i])` | 4-lane signed int8 dot product and accumulate |
| `PDOT16` | `rd, rs1, rs2` | `rd = Σ (rs1.h[i] * rs2.h[i])` | 2-lane signed int16 dot product into int32 |
| `PDOT16A`| `rd, rs1, rs2` | `rd += Σ (rs1.h[i] * rs2.h[i])` | 2-lane signed int16 dot product and accumulate |
| `POPA` | `rs1, rs2` | `ACC[i][j] += rs1[i] * rs2[j]` | 4×4 int32 matrix-tile outer-product accumulate |
| `ACCRD` | `rd, row, col` | `rd = ACC[row][col]` | Read 32-bit entry from 4×4 matrix tile accumulator |
| `ACCCLR` | — | `ACC[0..3][0..3] = 0` | Clear all entries in the 4×4 matrix tile accumulator |

---

## Repository Layout

```
3-SIPP-EM/
├── Makefile                    top-level build entry point (sim, test, bench, isa)
├── README.md                   core overview, specifications, and documentation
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
│   ├── three_sipp_em_core.sv   3-stage pipeline, ML dot-product, matrix accumulator
│   └── three_sipp_em_soc.sv    minimal SoC top (IMEM, DRAM, tohost)
├── shared/
│   └── three_sipp_esr/rtl/     hardened stateless leaf cells (ALU, MulDiv, RegFile, CSR, RVC)
├── tb/                         testbenches (tb_three_sipp_em, debug, isa, rvfi)
├── coremark/                   CoreMark bare-metal port + run scripts
├── dhrystone/                  Dhrystone 2.1 bare-metal port + run scripts
├── programs/                   test assembly sources & hex generators
├── tests/                      verdict checking helpers & expected.txt regression golden
└── docs/                       design notes & architectural specifications
```

---

## License

Released under the [MIT License](LICENSE) — free for commercial, research, and academic use.
