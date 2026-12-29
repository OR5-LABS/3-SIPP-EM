# Compact configuration

`three_sipp_em_core #(.COMPACT(1))` is a smaller version of the core with the same instructions,
custom instructions and interfaces. The default, `COMPACT=0`, is the full-speed core.
Part of the saving moves logic into DSP blocks: compact uses 26 of them, the default 6.

Synthesis and quick builds at commit `3cdbb26`:

| | Default | Compact |
|---|---|---|
| Core LUTs, synthesis | 6,428 | **3,497** (-46%) |
| Core LUTs, quick place and route | - | **3,478** |
| Core flip-flops, synthesis | 2,568 | 1,536 |
| DSP blocks | 6 | 26 |
| Fmax, quick place and route, Arty A7-100T (-1) | see `README.md` | 109.9 MHz |
| Dhrystone, simulation | 1.724 DMIPS/MHz | 1.709 DMIPS/MHz |
| CoreMark, simulation | 3.734 CoreMark/MHz | 3.734 CoreMark/MHz |
| 32x32 int8 matrix multiply, `PDOTA`, simulation | 21,977 cycles | 21,977 cycles |
| 32x32 int8 matrix multiply, `POPA`, simulation | 15,934 cycles | 15,934 cycles |


## On the board

Arty A7-100T (-1), full-effort build of commit `65ca4b4`, timing met at 110 MHz (WNS +0.353 ns). Logs: [fpga/arty_bench/results/compact/](../fpga/arty_bench/results/compact/).

| | Default, 110 MHz | Compact, 110 MHz |
| :--- | :---: | :---: |
| Core LUTs / registers / DSP | 6,396 / 2,568 / 6 | **3,587** / 1,542 / 26 |
| CoreMark/MHz, `rv32im` | 3.735 | 3.735 (410.9 CoreMark) |
| DMIPS/MHz | 1.725 | 1.709 (188.0 DMIPS) |

Most of the saving comes from moving the machine-learning arithmetic into 20 more DSP blocks (without them the compact core takes 5,814 LUTs in synthesis); the accelerator cycle counts are the same as in the default core. With compressed code (`rv32imac`): 3.592 CoreMark/MHz.

## What changes

`COMPACT=1` sets these parameters; each can also be set alone.

| Parameter | Default | Compact | Effect |
|---|---|---|---|
| `ACC_DSP` | 0 | 1 | Matrix unit: 16 DSP blocks, each one multiplier, product register and accumulator, instead of the same registers in logic. |
| `DOT_DSP` | 0 | 1 | The four int8 products of `PDOT`/`PDOTA` in DSP blocks. |
| `BTB_VRAM` | 0 | 1 | Valid and replacement bits of the BTB in LUTRAM instead of flip-flops. Reset does not clear them; they are empty after configuration. |
| `BTB_TAG` | 0 (all bits) | 10 | Partial tags. Code 128 KB apart can hit the wrong entry. |
| `BTB_TGT` | 0 (all bits) | 16 | Target bits stored; the rest come from the PC. A jump to another 128 KB block is mispredicted. |
| `DIV_ALIGN`, `DIV_STEP2` | 1, 1 | 0, 0 | Smaller divider: one quotient bit per cycle, only leading zeros of the dividend skipped. |
| `AMO_SHARE` | 0 | 1 | One comparator for `AMOMIN[U]`/`AMOMAX[U]`. |

The predictor options only affect speed: every prediction is checked in execute, also on
instructions that are not jumps, so a false hit costs two cycles and nothing else. The benchmark
programs fit in 64 KB, so they do not show the cost of partial tags in larger programs.
An ASIC version of `BTB_VRAM=1` would need the memory initialised; the FPGA does this itself.

## Measured points

Synthesis only (Vivado 2023.2, `arty_top` at 100 MHz, LUTs of the core), scores from simulation
(Dhrystone 20,000 runs, CoreMark 10 iterations). "-" means not simulated.

| Setting | LUTs | Divider | DSP | DMIPS/MHz | CoreMark/MHz |
|---|---|---|---|---|---|
| Default | 6,428 | 431 | 6 | 1.724 | 3.734 |
| `BTB_VRAM=1, BTB_TAG=10, BTB_TGT=16` | 5,988 | 431 | 6 | - | - |
| `DIV_ALIGN=0, DIV_STEP2=0` | 6,239 | 256 | 6 | - | - |
| `AMO_SHARE=1` | 6,329 | 430 | 6 | - | - |
| `DOT_DSP=1` | 5,854 | 432 | 16 | - | - |
| `ACC_DSP=1` | 4,420 | 431 | 22 | - | - |
| `COMPACT=1, ACC_DSP=0, DOT_DSP=0` (no extra DSP blocks) | 5,814 | 256 | 6 | - | - |
| **`COMPACT=1`** | **3,497** | 256 | 26 | 1.709 | 3.734 |

## Checks

Default (`COMPACT=0`), at commit `3cdbb26`: the synthesised netlist has the same registers, memories, DSP blocks and
outputs as commit `a2159d2`, each fed by the same logic (10,448 cells, 2,807 end points compared,
0 different). 400,000 random instructions in lockstep and all repository tests pass.

Compact (`COMPACT=1`), in simulation, at commit `65ca4b4`:

- 12,500,000 instructions of random programs compared with Spike, 0 differences; 28,045 debug halts
- at commit `3cdbb26` also 1 million instructions with 2-bit tags and 6-bit targets, which makes false BTB hits frequent
- riscv-tests 76 of 78, the same two failures as the default (`breakpoint` and `pmpaddr` need
  features this core does not have)
- certification tests (`verif/`) 145 of 145; all repository tests
- matrix benchmark: correct result (hash 1186966129), cycle counts as above

## Use

```bash
tests/compact.sh                                       # repository tests on the compact core
fpga/arty_bench/bench.sh -c -f 100                     # build and run on the Arty
VARGS=-GCOMPACT=1 fpga/arty_bench/sim.sh firmware.mem  # benchmark in simulation
```
