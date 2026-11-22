# CoreMark on 3-SIPP-EM

This directory contains the scripts and source files to run the [EEMBC CoreMark](https://www.eembc.org/coremark/) benchmark on the 3-SIPP-EM RV32IMAC processor with custom dot-product matrix-tile extensions.

## Toolchain & Environment

The benchmark is compiled for a 32-bit RISC-V target with the `IMAC + Zicsr` extensions.

- **Compiler**: RISC-V GCC Toolchain (`riscv64-unknown-elf-gcc` / `riscv-none-elf-gcc`)
- **Simulator**: Verilator 5.020
- **Architecture**: `RV32IMAC_ZICSR`
- **Compiler Flags**:
  ```bash
  -O2 -march=rv32imac_zicsr -mabi=ilp32 -nostdlib -fno-builtin -fno-tree-loop-distribute-patterns -fno-pic -Wl,--no-relax
  ```

## Performance Results

3-SIPP-EM achieves a score of **2.15 CoreMark/MHz** in simulation.

### Simulation
- **Environment**: Verilator testbench (`tb_three_sipp_em`)
- **Execution**: 1000 iterations (or 10 iterations via `run_coremark_10.sh`)
- **Cycles per Iteration**: ~463,080 cycles
- **CoreMark/MHz**: 2.15

## Usage

> Before running the simulation benchmark, you must first compile the Verilator simulator by running `./build.sh` in the root of the repository.

- To run full 1000-iteration test in the Verilator simulation:
  ```bash
  ./run_coremark.sh
  ```

- To run a short 10-iteration test in Verilator simulation:
  ```bash
  ./run_coremark_10.sh
  ```
