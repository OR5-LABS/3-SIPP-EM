<p align="center"><a href="https://or5.org"><img src="assets/or5-logo.png" alt="OR5 Labs" width="120"></a></p>

# Prajna

**AI/ML inference core with an int8 dot-product instruction**. Part of the OR5 Labs AstraV core family.

[![CI](https://github.com/OR5-LABS/prajna/actions/workflows/ci.yml/badge.svg)](https://github.com/OR5-LABS/prajna/actions/workflows/ci.yml)

> **Status: research prototype.** It builds and passes its own self-checking simulations (see [Test status](#test-status)). It has not been through architectural compliance testing, formal verification or silicon, and is not yet production-ready.

## Purpose

The family's AI/ML core: fused int8 dot-product instructions for quantised inference kernels.

| | |
|---|---|
| ISA | RV32IM + Zicsr + custom dot-product |
| Specialty | int8 dot products for inference. |
| License | MIT |

## Microarchitecture

- 3-stage in-order pipeline: IF, DE (decode, register read and execute), WB.
- Fused signed dot product: rs1 and rs2 each pack four signed 8-bit lanes.
- Matrix-multiply test (`run_matmul.sh`).

## Build and test

Requirements: Icarus Verilog 12, Python 3 (with `numpy` for the FPU vectors), and a RISC-V GCC. Scripts look for `riscv-none-elf-gcc` on `PATH`, or in the directory given by `RISCV_TC`. On Ubuntu, `gcc-riscv64-unknown-elf` works once aliased to the `riscv-none-elf-` prefix (see `.github/workflows/ci.yml`).

```bash
./run_tests.sh             # run every test and compare with tests/expected.txt
./run_tests.sh --baseline  # re-record the baseline after an intended change
```

`run_tests.sh` compares each script's exit code and PASS/FAIL verdict counts with the recorded baseline, because most testbenches end with `$finish` and exit 0 even on failure. Some tests include deliberate negative controls, so a baseline can contain expected FAIL lines.

## Test status

Recorded in an Ubuntu 24.04 container (Icarus Verilog 12, GCC 13.2 for RISC-V) on 19 September 2026.

| Script | Exit | PASS lines | FAIL lines | Result |
|---|---|---|---|---|
| `build.sh` | 0 | 1 | 0 | Pass (baseline) |
| `run_debug.sh` | 0 | 2 | 0 | Pass (baseline) |
| `run_matmul.sh` | 0 | 1 | 0 | Pass (baseline) |
| `run_rvfi.sh` | 0 | 1 | 0 | Pass (baseline) |

## Known limitations

- Integer (int8) arithmetic only; no floating point.
- No riscv-arch-test (RISCOF) results, riscv-formal proofs, coverage data, FPGA timing closure or ASIC results are published yet.

## Vendored dependencies

- Stateless datapath leaf cells from the AstraV-era Gandiva (ALU, multiply/divide, register file, immediate generator and related packages) are vendored in `shared/gandiva/rtl/`. They are an older snapshot and are **not** kept in sync with [OR5-LABS/gandiva](https://github.com/OR5-LABS/gandiva).
- Common test programs, linker script and `bin2hex.py` from the AstraV tree are vendored in `shared/sw/`.

## Design notes

The original author notes are in [`docs/design-notes.md`](docs/design-notes.md). They have not been re-verified; where they disagree with this README, this README and the tests are authoritative.

## The AstraV family

See [or5.org](https://or5.org) and the other OR5-LABS repositories. Each core has a distinct role; pick the one whose purpose matches your workload.

## License

MIT. See [LICENSE](LICENSE).
