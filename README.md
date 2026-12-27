<div align="center">

# 3-SIPP-EM

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV32IMAC-2ea44f" alt="ISA"/>
  <img src="https://img.shields.io/badge/CoreMark%2FMHz-3.74-0969da" alt="CoreMark/MHz"/>
  <img src="https://img.shields.io/badge/DMIPS%2FMHz-1.72-0969da" alt="DMIPS/MHz"/>
  <img src="https://img.shields.io/badge/Artix--7-110%20MHz-0969da" alt="Artix-7 clock"/>
  <img src="https://img.shields.io/badge/riscv--arch--test-145%2F145-2ea44f" alt="riscv-arch-test"/>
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

- **Back-to-back accumulation:** the dot-product and matrix units work in the last stage on forwarded operands, so accumulations chain every cycle
- **Misaligned loads and stores** complete in hardware as two memory accesses, without a trap; misaligned atomics trap, as the specification requires
- **Verification port:** RISC-V Formal Interface (RVFI) retirement trace
- **Plain SystemVerilog** without proprietary IP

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

The compact configuration has its own guide: [docs/compact.md](docs/compact.md). It maps the matrix and dot-product arithmetic to DSP blocks; the accelerators take the same number of cycles in both configurations.

**Accelerator speed-up** (int8 matrix product, simulation): 153,934 cycles with RV32IM code, 21,977 with `PDOTA` (**7.0×**), 15,934 with `POPA` (**9.7×**).

---

## Verification

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests (`riscv-arch-test`, Sail reference) | **145 / 145** |
| Random-instruction lockstep against a reference model | 2.4 million instructions, 0 mismatches |
| Bounded formal verification (`riscv-formal`) | **78 / 78** checks in each configuration |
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
| **Vivado** | 2023.2 *(optional)* | FPGA builds |

Set `RISCV_TC=/path/to/toolchain/bin` to point at a non-`PATH` toolchain.

---

## Build & Test

```bash
./build.sh            # smoke test: ALU, dot-product instructions, CSRs
./run_debug.sh        # in-core debug module self-check + negative control
./run_directed.sh     # directed tests, including halt/resume stress
./run_rvfi.sh         # RVFI trace self-check + negative control
./run_matmul.sh       # 4x4 int8 matrix-tile outer-product accumulate test
./run_negative.sh     # verify all three deliberate negative controls
./run_tests.sh        # full regression battery checked against tests/expected.txt
```

`make` runs the smoke test; `make help` lists the shortcuts for the other scripts.

Every script exits non-zero unless the test prints its `PASS` verdict.

---

## Repository Layout

```
3-SIPP-EM/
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
