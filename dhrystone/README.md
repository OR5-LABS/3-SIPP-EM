# Dhrystone on 3-SIPP-EM

This directory contains a bare-metal **Dhrystone 2.1** port for the **3-SIPP-EM RV32IMAC** processor.

## Toolchain & Environment

The benchmark is compiled for a 32-bit RISC-V target with the `IMAC + Zicsr` extensions.

- **Compiler**: RISC-V GCC Toolchain (`riscv64-unknown-elf-gcc` / `riscv-none-elf-gcc`)
- **Simulator**: Verilator 5.020
- **Architecture**: `RV32IMAC_ZICSR`
- **Compiler Flags**:
  ```bash
  -O2 -march=rv32imac_zicsr -mabi=ilp32 -nostdlib -fno-builtin -fno-pic -Wl,--no-relax
  ```

## Performance Results

3-SIPP-EM achieves a score of **0.785 DMIPS/MHz** in simulation.

### Simulation
- **Environment**: Verilator testbench (`tb_three_sipp_em`)
- **Execution**: Configurable run count (default 50,000 runs)
- **DMIPS/MHz**: 0.785

---

## Directory Layout

```
dhrystone/
├── run_dhrystone.sh            Simulation run script (Verilator)
└── src/
    ├── dhry.h                  Dhrystone 2.1 header
    ├── dhry_1.c                Dhrystone 2.1 main body
    ├── dhry_2.c                Dhrystone 2.1 procedures
    ├── dhry_port.c             Bare-metal RISC-V port (UART + mcycle timer)
    ├── string.h                Freestanding string definitions
    ├── start.S                 CRT0: stack setup, data copy, BSS clear, _start → main
    ├── link.ld                 Linker script (IMEM @ 0x0, DRAM @ 0x8000_0000)
    └── build_dhrystone.sh      Low-level compiler driver
```

## Usage

```bash
./run_dhrystone.sh [RUNS]
```
