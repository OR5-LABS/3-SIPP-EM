<div align="center">

# 3-SIPP-EM

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV32IMAC-2ea44f" alt="ISA"/>
  <img src="https://img.shields.io/badge/CoreMark%2FMHz-3.74-0969da" alt="CoreMark/MHz"/>
  <img src="https://img.shields.io/badge/DMIPS%2FMHz-1.72-0969da" alt="DMIPS/MHz"/>
  <img src="https://img.shields.io/badge/Artix--7-110%20MHz-0969da" alt="Artix-7 clock"/>
  <img src="https://img.shields.io/badge/Certification-145%2F145-2ea44f" alt="Certification"/>
  <img src="https://img.shields.io/badge/License-MIT-lightgrey" alt="License"/>
</p>

<p align="center">
  <a href="#performance">Performance</a> ·
  <a href="#verification">Verification</a> ·
  <a href="#build--test">Build &amp; Test</a> ·
  <a href="tests.md">Test report</a> ·
  <a href="https://or5.org">or5.org</a> ·
  <a href="https://www.linkedin.com/company/open-risc-v/">LinkedIn</a>
</p>

</div>

**An RV32IMAC core for machine learning at the edge.** 3-SIPP-EM puts int8 and int16 dot products and a 4×4 matrix accumulator directly into a 3-stage in-order pipeline, so quantized inference kernels run without a separate accelerator.

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC_Zicsr` (with the Zicntr `cycle`/`instret` counters) + Custom ML Dot-Product / Matrix-Tile Extensions |
| **Microarchitecture** | 3-stage in-order (`F` → `X` → `W`), 128-entry BTB + 256-entry gshare + 8-entry return stack |
| **Vector / ML** | Fused int8/int16 dot products (`PDOT`/`PDOTA`/`PDOT16`/`PDOT16A`), 4×4 int32 matrix tile (`POPA`/`ACCRD`/`ACCCLR`) |
| **Privilege Modes** | Machine (M) |
| **Bus Interfaces** | Native instruction and data ports for synchronous-read memory (address one cycle before data); no wait states, no AXI/AHB bridge |
| **Debug** | In-core DMI-style registers (`RISCV_DEBUG`): halt, resume, GPR and `dpc` access, EBREAK entry. No JTAG, single-step or memory access |
| **Target FPGA** | Digilent Arty A7-100T |

---

## Features

- **3-Stage In-Order Pipeline:** `F → X → W` with X-result bypassing; dot-product and matrix units work in W on bypassed operands, so accumulations chain every cycle
- **Full Standard Extension Coverage:** Complete support for `I` (base integer), `M` (hardware multiply/divide), `A` (atomics), `C` (16-bit compressed instructions), and `Zicsr` (CSR access)
- **Fused Dot-Product & Matrix-Tile Acceleration:** In-pipeline `PDOT`/`PDOTA` (4-lane int8), `PDOT16`/`PDOT16A` (2-lane int16), and `POPA`/`ACCRD`/`ACCCLR` (4×4 int32 matrix-tile outer-product accumulator)
- **Hardware-Resolved Misalignment:** Unaligned loads and stores are handled natively in hardware via multi-beat bus sequencing without raising exceptions; misaligned atomics trap, as the specification requires
- **RISC-V Debug & RVFI:** Integrated DMI debug support (halt, abstract GPR read/write, resume) and RISC-V Formal Interface (RVFI) retirement trace
- **Clean Synthesizable RTL:** Pure SystemVerilog with no proprietary IP, simulated with Verilator and run on the Digilent Arty A7-100T

---

## Performance

Measured on a Digilent Arty A7-100T, code and data in on-chip block RAM, GCC 14.2.0. CoreMark uses the unmodified EEMBC sources and runs for more than 10 seconds; Dhrystone is built without inlining.

| Benchmark | Default | at 110 MHz | Compact | at 110 MHz |
| :--- | :---: | :---: | :---: | :---: |
| CoreMark, `rv32im` | **3.735 CoreMark/MHz** | 410.9 CoreMark | **3.735 CoreMark/MHz** | 410.9 CoreMark |
| CoreMark, `rv32imac` | **3.592 CoreMark/MHz** | 395.1 CoreMark | **3.592 CoreMark/MHz** | 395.1 CoreMark |
| Dhrystone 2.1 | **1.725 DMIPS/MHz** | 189.7 DMIPS | **1.709 DMIPS/MHz** | 188.0 DMIPS |

Board logs: [fpga/arty_bench/results/](fpga/arty_bench/results/). Compiler flags: [tests.md](tests.md). To reproduce the scores: [fpga/arty_bench/](fpga/arty_bench/).

---

## FPGA Implementation

Core only, placed and routed with AMD Vivado 2023.2 for the Artix-7 `xc7a100tcsg324-1` (slowest speed grade).

| | Default | Compact |
| :--- | :---: | :---: |
| Clock (timing met) | 110 MHz | 110 MHz |
| LUTs | 6,511 | **3,475** |
| Registers | 2,582 | 1,536 |
| DSP blocks | 6 | 26 |
| Block RAM | 0 | 0 |

The compact configuration has its own guide: [docs/compact.md](docs/compact.md). The compact configuration maps the matrix and dot-product arithmetic to DSP blocks; the accelerators take the same number of cycles in both configurations.

**Accelerator speed-up** (int8 matrix product, simulation): 153,934 cycles with RV32IM code, 21,977 with `PDOTA` (**7.0×**), 15,934 with `POPA` (**9.7×**).

---

## Verification

| Method | Result |
| :--- | :--- |
| RISC-V certification tests (`riscv-arch-test`, Sail reference) | **145 / 145** |
| Random-instruction lockstep against a reference model | 2.4 million instructions, 0 mismatches |
| Bounded formal verification (`riscv-formal`, default configuration) | **78 / 78** checks |
| Upstream `riscv-tests` | 76 / 78 |
| Regression suite | 6 / 6 scripts |
| Hardware | CoreMark and Dhrystone validated on the Arty A7-100T, both configurations |

The full test report, with the versions, configurations and logs behind each result, is in [tests.md](tests.md).

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.018 or later | Cycle-accurate RTL simulation |
| **Python** | 3.10 or later | Hex image conversion |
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
make directed     # directed tests, including halt/resume stress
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
./run_directed.sh     # directed tests, including halt/resume stress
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
│   ├── three_sipp_fetch.sv     fetch, branch prediction, compressed-instruction alignment
│   ├── three_sipp_div.sv       iterative divider
│   ├── three_sipp_alu.sv       RV32I ALU
│   ├── three_sipp_em_core.sv   pipeline, custom instructions, CSRs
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
