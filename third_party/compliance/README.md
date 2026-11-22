# Vendored riscv-tests compliance sources

Used by [`../../run_isa.sh`](../../run_isa.sh).

## `riscv-tests/`

Test sources from the official [riscv-software-src/riscv-tests](https://github.com/riscv-software-src/riscv-tests)
ISA suite, copied **unmodified**. Licence: BSD 3-clause, see
[`riscv-tests/LICENSE`](riscv-tests/LICENSE) (Copyright (c) 2012-2015, The
Regents of the University of California).

Only what `run_isa.sh` needs is vendored:

| Path | Contents |
|---|---|
| `riscv-tests/isa/rv32ui`, `rv32um`, `rv32ua`, `rv32uc`, `rv32mi` | the RV32 suites that are run |
| `riscv-tests/isa/rv64ui`, `rv64ua`, `rv64uc`, `rv64mi`, `rv64si` | only the test bodies that the RV32 wrappers `#include` — upstream keeps the shared body in the RV64 directory and the RV32 file is a thin wrapper around it |
| `riscv-tests/isa/macros/scalar/test_macros.h` | the `TEST_*` macros the bodies use |

The `Makefrag` build fragments are not vendored; `run_isa.sh` enumerates and
builds the sources itself.

## `env_p/`

The riscv-tests "p" (physical memory, no virtual memory) environment, adapted
for the 3-SIPP-EM SoC. The adaptation is described in the header of
[`env_p/riscv_test.h`](env_p/riscv_test.h); in short, 3-SIPP-EM is a machine-mode
only RV32 core, the image is linked at `0x8000_0000` (the base of the unified
RAM in `tb/tb_three_sipp_em_isa.sv`), and the result is stored to the memory-mapped
tohost register at `0x2000_0000` instead of a tohost symbol polled by a host
front-end. `env_p/encoding.h` defines only the constants the vendored sources
and `riscv_test.h` use, with the names and values of the RISC-V privileged
specification.

The upstream `riscv-test-env` submodule (which carries the full generated
`encoding.h` and the original `p/` environment) is not vendored.
