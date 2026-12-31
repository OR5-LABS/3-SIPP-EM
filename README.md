<div align="center">

# 3-SIPP-EM

**A 3-stage RV32IMAC core with int8 and int16 dot-product and matrix instructions, for quantised machine-learning kernels**

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV32IMAC-orange" alt="ISA"/>
  <img src="https://img.shields.io/badge/Pipeline-3--stage%20in--order-purple" alt="Pipeline"/>
  <img src="https://img.shields.io/badge/CoreMark%2FMHz-3.74-0969da" alt="CoreMark/MHz"/>
  <img src="https://img.shields.io/badge/DMIPS%2FMHz-1.72-0969da" alt="DMIPS/MHz"/>
  <img src="https://img.shields.io/badge/Artix--7-110%20MHz-0969da" alt="Artix-7 clock"/>
  <a href="https://github.com/OR5-LABS/3-SIPP-EM/actions/workflows/ci.yml"><img src="https://github.com/OR5-LABS/3-SIPP-EM/actions/workflows/ci.yml/badge.svg" alt="CI"/></a>
  <img src="https://img.shields.io/badge/License-MIT-green" alt="License"/>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5" alt="LinkedIn"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-brightgreen" alt="or5.org"/></a>
</p>

</div>

![Block diagram of 3-SIPP-EM: three pipeline stages and result register, dot-product units and matrix accumulator](diagram.svg)

## Overview

3-SIPP-EM executes dot products and 4×4 matrix accumulation inside its pipeline, next to the standard RV32IMAC instructions. Quantised inference kernels run as ordinary code on one core.

|  |  |
| :--- | :--- |
| **ISA** | `RV32IMAC_Zicsr_Zifencei`, counters `cycle` and `instret`, custom dot-product and matrix instructions |
| **Pipeline** | 3 stages in order (`F` → `X` → `W`), 128-entry two-way BTB, 256-entry gshare, 8-entry return stack |
| **Dot products** | Four int8 or two int16 products per instruction, with or without accumulation |
| **Matrix unit** | 4×4 accumulators of 32 bits, 16 int8 products per instruction |
| **Privilege modes** | Machine (M) |
| **Memory interface** | Separate instruction and data ports for synchronous memory: address in one cycle, data in the next |
| **Debug** | Register port (`RISCV_DEBUG`): halt, resume, GPR and `dpc` access, `EBREAK` entry |
| **Target FPGA** | Digilent Arty A7-100T |

## Features

- **Accumulation every cycle:** `PDOTA`, `PDOT16A` and `POPA` run back to back, directly after the load of their operands
- **Branch prediction:** a correctly predicted branch, jump or return costs one cycle, a wrong prediction three
- **Early-finish divider:** two quotient bits per cycle, small quotients finish sooner
- **Misaligned loads and stores** complete in hardware as two memory accesses
- **Event counters:** loads, stores, branches and taken branches in `mhpmcounter3` to `mhpmcounter6`
- **Verification port:** RVFI trace (`RISCV_FORMAL`)
- **Two configurations:** default, and compact with the arithmetic of the custom instructions in DSP blocks
- **Plain SystemVerilog** without proprietary IP

## Performance

Measured on the Digilent Arty A7-100T, code and data in on-chip block RAM, GCC 14.2.0, unmodified EEMBC CoreMark sources.

| Benchmark | Default, per MHz | at 110 MHz | Compact, per MHz | at 110 MHz |
| :--- | :---: | :---: | :---: | :---: |
| CoreMark, `rv32im` | **3.735** | 410.9 | **3.735** | 410.9 |
| CoreMark, `rv32imac` | **3.592** | 395.1 | **3.592** | 395.1 |
| Dhrystone 2.1 | **1.725** | 189.7 DMIPS | **1.709** | 188.0 DMIPS |

int8 matrix product, 32×32, cycles in simulation, the same in both configurations:

| RV32IM code | `PDOTA` | `POPA` |
| :---: | :---: | :---: |
| 153,934 | 21,977 (7.0×) | 15,934 (9.7×) |

Benchmark design and commands: [fpga/arty_bench/](fpga/arty_bench/README.md).

## FPGA Implementation

The core in the benchmark SoC, placed and routed with AMD Vivado 2023.2 for the Artix-7 `xc7a100tcsg324-1`.

|  | Default | Compact |
| :--- | :---: | :---: |
| Clock (timing met) | 110 MHz | 110 MHz |
| LUTs | 6,396 | 3,587 |
| Registers | 2,568 | 1,542 |
| DSP blocks | 6 | 26 |
| Block RAM | 0 | 0 |

The compact configuration (`COMPACT=1`) has the same instructions: [docs/compact.md](docs/compact.md).

## Verification

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests (Sail reference) | **145 / 145** in both configurations |
| Random programs against Spike | 28,000,000 instructions, 0 differences |
| Bounded formal checks (`riscv-formal`) | **78 / 78** in both configurations |
| Upstream `riscv-tests` | 76 / 78 |
| CoreMark and Dhrystone on the board | validated in both configurations |

Full report: [tests.md](tests.md).

## Getting Started

### Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| Verilator | 5.020 or later | RTL simulation |
| RISC-V GCC | 13.2 or later, `riscv-none-elf-*` or `riscv64-unknown-elf-*` | Test programs and firmware |
| Python | 3.10 or later | Memory images |
| Vivado | 2023.2 | FPGA builds |

`RISCV_TC=/path/to/toolchain/bin` selects a toolchain that is not on `PATH`.

### Build and test

```bash
./build.sh            # smoke test: ALU, multiply, divide, memory, dot products
./run_debug.sh        # debug port: halt, register access, resume
./run_directed.sh     # directed tests and halts at random moments
./run_rvfi.sh         # consistency of the RVFI trace
./run_matmul.sh       # 4x4 int8 matrix product
./run_negative.sh     # planted errors must be detected
./run_tests.sh        # all of the above, compared with tests/expected.txt
tests/compact.sh      # all of the above on the compact configuration
```

## Custom Instructions

Opcode custom-0 (`0x0B`), R-type format, `funct7` = 0.

| funct3 | Instruction | Operation |
| :--- | :--- | :--- |
| 0 | `PDOT` | rd = sum of four signed int8 products of rs1 and rs2 |
| 1 | `PDOTA` | rd = rd + the same sum |
| 2 | `PDOT16` | rd = sum of two signed int16 products |
| 3 | `PDOT16A` | rd = rd + the same sum |
| 4 | `POPA` | ACC[i][j] += rs1.byte[i] × rs2.byte[j], for i, j = 0 to 3 |
| 5 | `ACCRD` | rd = ACC[rs1[3:0]], index 4 × i + j |
| 6 | `ACCCLR` | ACC = 0 |

Sums keep the low 32 bits. Timing: [docs/design-notes.md](docs/design-notes.md#instruction-timing).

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
│   └── three_sipp_esr/rtl/     older 3-SIPP-ESR files; this core uses the package,
│                               register file, CSR file, compressed-instruction expander
│                               and immediate generator
├── tb/                         testbenches (tb_three_sipp_em, debug, halt, rvfi)
├── programs/                   smoke and matrix test programs (assembly)
├── tests/                      verdict checking helpers & expected.txt baseline
├── sw/directed/                directed test programs
├── verif/                      architecture tests, random tests, result files
├── fpga/arty_bench/            benchmark design for the Arty A7-100T
└── docs/                       design notes, compact configuration
```

## Documentation

- [tests.md](tests.md): all tests and results
- [docs/design-notes.md](docs/design-notes.md): microarchitecture and instruction timing
- [docs/compact.md](docs/compact.md): compact configuration and its parameters
- [verif/README.md](verif/README.md): set-up of the reference tests
- [fpga/arty_bench/README.md](fpga/arty_bench/README.md): benchmark design for the Arty A7-100T

## License

Released under the [MIT License](LICENSE).
