<div align="center">

# 3-SIPP-EM

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV32IMAC-green" alt="ISA"/>
  <img src="https://img.shields.io/badge/Extensions-Zicsr%20%2B%20ML-blue" alt="Extensions"/>
  <img src="https://img.shields.io/badge/License-MIT-green" alt="License"/>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-brightgreen?logo=google-chrome" alt="Visit or5.org"/></a>
</p>

</div>

A compact **RV32IMAC** 3-stage pipelined core written in SystemVerilog. Engineered for edge AI and quantized neural network inference, 3-SIPP-EM integrates fused int8/int16 dot-product hardware and a 4×4 int32 matrix-tile accumulator directly into its integer execution datapath.

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC_Zicsr` + Custom ML Dot-Product / Matrix-Tile Extensions |
| **Microarchitecture** | 3-stage in-order pipeline (`IF` → `DE` → `WB`) with operand forwarding |
| **Vector / ML** | Fused int8/int16 dot products (`PDOT`/`PDOTA`/`PDOT16`/`PDOT16A`), 4×4 int32 matrix tile (`POPA`/`ACCRD`/`ACCCLR`) |
| **Privilege Modes** | Machine (M) |
| **Bus Interfaces** | Native Harvard IMEM/DRAM memory ports |
| **Debug** | RISC-V Debug Module with DMI abstract commands (`RISCV_DEBUG`) |
| **Target FPGA** | Digilent Arty A7-100T |

---

## Features

- **3-Stage In-Order Pipeline:** Low-latency `IF → DE → WB` datapath with full operand forwarding and single-cycle branch resolution
- **Full Standard Extension Coverage:** Complete support for `I` (base integer), `M` (hardware multiply/divide), `A` (atomics), `C` (16-bit compressed instructions), and `Zicsr` (CSR access)
- **Fused Dot-Product & Matrix-Tile Acceleration:** In-pipeline `PDOT`/`PDOTA` (4-lane int8), `PDOT16`/`PDOT16A` (2-lane int16), and `POPA`/`ACCRD`/`ACCCLR` (4×4 int32 matrix-tile outer-product accumulator)
- **Hardware-Resolved Misalignment:** Unaligned loads and stores are handled natively in hardware via multi-beat bus sequencing without raising exceptions
- **RISC-V Debug & RVFI:** Integrated DMI debug support (halt, abstract GPR read/write, resume) and RISC-V Formal Interface (RVFI) retirement trace
- **Clean Synthesizable RTL:** Pure SystemVerilog with no proprietary IP, tested on Digilent Arty A7-100T and verified across Verilator and Vivado

---

## Resource Utilization

Synthesized and implemented using **AMD Vivado 2023.2** targeting the **Arty A7-100T** (`xc7a100tcsg324-1`) evaluation board.

| Configuration | LUTs | BRAM | DSP |
| :--- | :---: | :---: | :---: |
| **Default** (`RV32IMAC_Zicsr` + ML, M-mode) | 6,574 | 0 | 14 |

---

## Benchmark Metrics

Measured on a Digilent Arty A7-100T at 32 MHz.

| Benchmark | Per MHz | At 32 MHz |
| :--- | :--- | :--- |
| **CoreMark 1.0** (1408 iterations) | **2.797 CoreMark/MHz** | 89.5 CoreMark |
| **Dhrystone 2.1** (500,000 runs, no inlining) | **1.678 DMIPS/MHz** | 53.7 DMIPS |

Toolchain: GCC 14.2.0.

- CoreMark: `-march=rv32imac_zicsr -mabi=ilp32 -O3 -funroll-all-loops -finline-limit=10000 --param max-inline-insns-auto=200 -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`
- Dhrystone: `-march=rv32im_zicsr -mabi=ilp32 -O3 -fno-inline -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`

Code and data run from on-chip block RAM. To reproduce, see [fpga/arty_bench/](fpga/arty_bench/).

Detailed results: **[tests.md](tests.md)**

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.018 or later | Cycle-accurate RTL simulation |
| **Icarus Verilog** | 12.0 or later | Core simulation (`iverilog` / `vvp`) |
| **Python** | 3.10 or later | Test-program builders and co-simulation |
| **RISC-V GCC** | 13.0 or later (`riscv-none-elf-*` or `riscv64-unknown-elf-*`) | Compiling firmware and test programs |
| **Vivado** | 2023.2 *(optional)* | FPGA synthesis and implementation for Digilent Arty A7-100T (xc7a100tcsg324-1) |

Set `RISCV_TC=/path/to/toolchain/bin` to point at a non-`PATH` toolchain.

---

## Build & Test

A single top-level **Makefile** covers the most common workflows. For fine-grained control every action is also available directly through the shell runners.

### Makefile targets

```bash
make              # compile RTL + run self-checking smoke test
make debug        # RISC-V Debug Module verification
make rvfi         # RISC-V Formal Interface trace self-check
make matmul       # 4x4 int8 matrix-tile outer-product accumulate test
make test         # full regression battery checked against tests/expected.txt
make clean        # remove simulation and build artifacts
make help         # list all targets
```

### All shell actions

```bash
./build.sh            # smoke test: ALU, dot-product instructions, CSRs
./run_debug.sh        # in-core debug module self-check + negative control
./run_rvfi.sh         # RVFI trace self-check + negative control
./run_matmul.sh       # 4x4 int8 matrix-tile outer-product accumulate test
./run_negative.sh     # verify all three deliberate negative controls
./run_tests.sh        # full regression battery checked against tests/expected.txt
```

Every action exits non-zero if the testbench reports `FAIL`, `TIMEOUT`, `MISMATCH`, or does not print its `PASS` verdict.

For in depth results and per-test details: **[tests.md](tests.md)**.

---

## Repository Layout

```
3-SIPP-EM/
├── Makefile                    top-level build & test entry point
├── build.sh                    Verilator smoke build & test driver
├── run_debug.sh                Debug-Module verification driver
├── run_rvfi.sh                 RVFI retirement verification driver
├── run_matmul.sh               matrix-tile engine verification driver
├── run_negative.sh             meta-test runner for negative controls
├── run_tests.sh                regression runner (checks against tests/expected.txt)
├── tests.md                    comprehensive verification & test report
├── rtl/
│   ├── three_sipp_em_core.sv   3-stage pipeline, ML dot-product, matrix accumulator
│   └── three_sipp_em_soc.sv    minimal SoC wrapper (IMEM, DRAM, tohost)
├── shared/
│   └── three_sipp_esr/rtl/     shared leaf cells (ALU, MulDiv, RegFile, CSR, RVC,
│                               ImmGen, Branch, Decode, PMP)
├── tb/                         testbenches (tb_three_sipp_em, debug, rvfi)
├── programs/                   assembly smoke test builders
├── tests/                      verdict checking helpers & expected.txt baseline
└── docs/                       design notes & architectural specifications
```

---

## License

Released under the [MIT License](LICENSE) — free for commercial, research, and academic use.
