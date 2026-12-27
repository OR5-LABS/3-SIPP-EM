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

## Resource Utilization

Implemented with **AMD Vivado 2023.2** on the **Arty A7-100T** (`xc7a100tcsg324-1`, slowest speed grade) at 110 MHz, timing met (WNS +0.031 ns, WHS +0.076 ns).

| Configuration | LUTs | Registers | BRAM | DSP |
| :--- | :---: | :---: | :---: | :---: |
| **Core** (`RV32IMAC_Zicsr` + ML, M-mode) | 6,511 | 2,582 | 0 | 6 |
| Whole benchmark design (core, 96 KB RAM, UART) | 6,569 | 2,717 | 24 | 6 |

**Compact configuration** (`COMPACT=1`, same instructions and interfaces), measured on the same board (RTL commit `3cdbb26`, WNS +0.079 ns):

| | Default, 110 MHz | Compact, 110 MHz |
| :--- | :---: | :---: |
| Core LUTs / registers / DSP | 6,511 / 2,582 / 6 | **3,475** / 1,536 / 26 |
| CoreMark/MHz, `rv32im` | 3.735 | 3.735 (410.9 CoreMark) |
| DMIPS/MHz | 1.725 | 1.709 (188.0 DMIPS) |

Most of the saving comes from moving the machine-learning arithmetic into 20 more DSP blocks (without them the compact core takes 5,814 LUTs in synthesis); the accelerator cycle counts are the same as in the default core. Logs: [fpga/arty_bench/results/compact/](fpga/arty_bench/results/compact/). Details: [docs/compact.md](docs/compact.md).

---

## Benchmark Metrics

Measured on a Digilent Arty A7-100T at 110 MHz (RTL commit `ea5b8c7`), code and data in on-chip block RAM, GCC 14.2.0.

| Benchmark | Per MHz | At 110 MHz | Previous RTL, at 32 MHz |
| :--- | :---: | :---: | :---: |
| **CoreMark 1.0**, `rv32imac` | **3.592 CoreMark/MHz** | 395.1 CoreMark | 2.797 (89.5) |
| **CoreMark 1.0**, `rv32im` | **3.735 CoreMark/MHz** | 410.9 CoreMark | not measured |
| **Dhrystone 2.1** (500,000 runs, no inlining) | **1.725 DMIPS/MHz** | 189.7 DMIPS | 1.678 (53.7) |

CoreMark ran 5,500 iterations (13.4 s) with the unmodified EEMBC sources. Board output and timing: [fpga/arty_bench/results/](fpga/arty_bench/results/). To reproduce, see [fpga/arty_bench/](fpga/arty_bench/). Compiler flags are in tests.md; scores built with other flags or memory systems are not directly comparable.

Detailed results: **[tests.md](tests.md)**

---

## Verification

RTL commit `ea5b8c7`. All tests are simulations, except the formal checks and the board.

| Test | Result |
| :--- | :--- |
| RISC-V certification tests | **145 of 145** |
| Bounded formal checks (`riscv-formal`), default configuration | 78 of 78; no counterexample within 10 cycles from reset (24 for `liveness`) |
| Random programs in lockstep with an instruction-set model | 2,400,000 instructions, 0 mismatches, 15,448 debug halts included |
| Upstream `riscv-tests` | 76 of 78 |
| Repository scripts (smoke, debug, directed, matrix, trace, negative controls) | 6 of 6 pass |
| Matrix and dot-product benchmark | correct result |
| Arty A7-100T | CoreMark and Dhrystone validated at 110 MHz |

Certification tests: `riscv-arch-test` `ff048d2` with expected results from the Sail model 0.17.1; only what the core declares is selected. The lockstep model is an independent instruction-set simulator written for this project. Failing `riscv-tests` need features the configuration does not have; each is listed in [tests.md](tests.md).

The compact configuration (`3cdbb26`) passed the same simulation tests: certification 145 of 145, 2,400,000 lockstep instructions, `riscv-tests` 76 of 78, all scripts, the matrix benchmark, and the board at 110 MHz. Not covered: the certification suite has no tests for the custom instructions or the debug unit, and its 12 interrupt tests show nothing here because the core has no interrupt inputs. The formal checks cover the default configuration only, not the compact one, and do not check divider arithmetic. Details and logs: [tests.md](tests.md), [verif/results/](verif/results/).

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
