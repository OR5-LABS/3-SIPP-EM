# Test report: 3-SIPP-EM

## 1. Summary

- **Tested RTL:** commit `65ca4b4`; the RTL of the published version is identical in every line of code
- **Configurations:** default, and compact (`COMPACT=1`)
- **Tools:** Verilator 5.036, GCC 14.2.0, Sail RISC-V model 0.17.1, Spike `7d673bd`, Yosys 0.72+120, Vivado 2023.2

| Test | What it checks | Amount | Result | Section |
| :--- | :--- | :--- | :--- | :--- |
| Repository regression | basic functions, by self-checking programs | 6 scripts × 2 configurations | all pass | [2](#2-repository-regression) |
| Architecture tests | ISA behaviour against the Sail model | 145 programs × 2 | 145 / 145 | [4](#4-risc-v-architecture-tests) |
| Random programs against Spike | every register, store, trap and CSR result | 28,000,000 instructions | 0 differences | [5](#5-random-programs-against-spike) |
| Upstream `riscv-tests` | single instructions and machine mode | 78 programs × 2 | 76 / 78 | [6](#6-upstream-riscv-tests) |
| `riscv-formal` | instruction results, PC, registers, progress | 78 checks × 2, and 4 at depth 13 | all pass | [7](#7-formal-checks) |
| Proofs of compact units | equality with a reference | 3 units | proven | [7](#7-formal-checks) |
| Debug halts at random moments | no instruction lost or repeated | 2 × 28,045 halts | 0 failures | [8](#8-special-tests) |
| Divider unit against C arithmetic | quotients and remainders of the compact divider | 4,000,676 divides | 0 wrong | [8](#8-special-tests) |
| int8 matrix benchmark | custom instructions against RV32IM code | 3 versions × 2 | equal results | [8](#8-special-tests) |
| Embench-IoT 1.0 | 19 application programs | 19 programs | 19 / 19 correct | [8](#8-special-tests) |
| All instruction codes | decoding | 2³⁰ + 49,152 codes | 0 errors | [9](#9-check-of-all-instruction-codes) |
| CoreMark and Dhrystone | the core on the FPGA | 6 runs | all validated | [11](#11-board) |
| Place and route | timing of the full design | 2 builds | timing met | [12](#12-fpga-implementation) |

## 2. Repository regression

`./run_tests.sh` runs every script and compares its exit code and its number of PASS and FAIL lines with [tests/expected.txt](tests/expected.txt). `tests/compact.sh` does the same with `COMPACT=1`.

| Script | What it checks | PASS lines | FAIL lines of negative controls | Default | Compact |
| :--- | :--- | :---: | :---: | :---: | :---: |
| `build.sh` | Smoke program: ALU, multiply, divide, branches, memory, dot products | 2 | 0 | pass | pass |
| `run_debug.sh` | Debug port: halt, read and write a register, read `dpc`, resume | 2 | 0 | pass | pass |
| `run_matmul.sh` | 4×4 int8 matrix product with `POPA`, `ACCRD`, `ACCCLR`; 16 results | 2 | 0 | pass | pass |
| `run_negative.sh` | Three planted errors in the debug, matrix and trace tests | 1 | 3 | pass | pass |
| `run_rvfi.sh` | RVFI trace of the smoke program: order, next PC, instruction word, `x0`, store data | 2 | 0 | pass | pass |
| `run_directed.sh` | 12 directed programs and the halt test | 13 | 0 | pass | pass |

## 3. Directed tests

Programs in [sw/directed/](sw/directed/), started by `run_directed.sh`. Each program checks itself and stores its verdict.

| Program | What it covers | Result |
| :--- | :--- | :--- |
| `amo_misaligned` | Misaligned atomics trap with the right cause and address and leave memory unchanged | pass |
| `csr_illegal` | Writes to read-only CSRs and accesses to undefined CSRs trap | pass |
| `csr_unknown` | Undefined CSRs trap on reads and writes; required CSRs read 0 | pass |
| `csr_warl` | `mstatus` keeps its implemented bits, `MPP` reads machine mode, `mie` reads 0 | pass |
| `hpm_events` | `mhpmcounter3` to `mhpmcounter6` count loads, stores, branches and taken branches | pass |
| `mcycle_write` | `mcycle` and `mcycleh` can be written | pass |
| `mepc_bit0` | Bit 0 of `mepc` is zero | pass |
| `minstret_write` | The next instruction reads the value written to `minstret` | pass |
| `undef_base` | Undefined load, store and `JALR` codes trap | pass |
| `undef_custom` | Custom-0 with `funct3` = 7 traps | pass |
| `undef_rvc` | The eleven codes of Zcb and four reserved 16-bit codes trap; `mtval` holds the code | pass |
| `undef_system` | `ECALL`, `EBREAK`, `MRET`, `WFI` with a register field that is not zero trap | pass |
| `halt_stress` | 200 loop iterations with atomics and multiplies while the core is halted and resumed at random | pass |

## 4. RISC-V architecture tests

Suite: `riscv-arch-test`, commit `ff048d2`. Reference: Sail RISC-V model 0.17.1. Compiler: GCC 15.2.0. Simulator: Verilator 5.036. The tests are chosen from the description of the core in [verif/act/mkconfig.py](verif/act/mkconfig.py) and check themselves.

| Group | Subject | Default | Compact |
| :--- | :--- | :--- | :--- |
| `priv/Exceptions` | exceptions and their CSRs | 7 / 7 | 7 / 7 |
| `priv/Interrupts` | interrupt CSRs | 12 / 12 | 12 / 12 |
| `priv/Sm` | machine-mode CSRs | 29 / 29 | 29 / 29 |
| `rv32i/I` | base instructions | 39 / 39 | 39 / 39 |
| `rv32i/M` | multiply and divide | 8 / 8 | 8 / 8 |
| `rv32i/Zaamo` | atomic operations | 9 / 9 | 9 / 9 |
| `rv32i/Zalrsc` | `LR.W`, `SC.W` | 2 / 2 | 2 / 2 |
| `rv32i/Zca` | 16-bit instructions | 26 / 26 | 26 / 26 |
| `rv32i/Zicntr` | counters | 2 / 2 | 2 / 2 |
| `rv32i/Zicsr` | CSR instructions | 6 / 6 | 6 / 6 |
| `rv32i/Zifencei` | `FENCE.I` | 1 / 1 | 1 / 1 |
| `rv32i/Zmmul` | multiply | 4 / 4 | 4 / 4 |
| **Total** |  | **145 / 145** | **145 / 145** |

## 5. Random programs against Spike

Each program runs on the RTL and on Spike `7d673bd` at the same time ([verif/spike/](verif/spike/)). Spike executes the standard instructions; the custom-0 instructions are executed by a separate model written from the instruction list. After every instruction the bench compares address, code, trap, destination register, stored words, the RVFI report, `mstatus`, `mie`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval`, `minstret` and the matrix accumulator; at the end of a program it compares the memory.

The generator makes straight code, forward branches, loops, calls and returns, indirect jumps, self-modified code with `FENCE.I`, misaligned accesses, `LR`/`SC` pairs, atomics and divides in close sequence, CSR accesses, `MRET`, chains in which a fresh result is used at once, the custom instructions, and undefined 32-bit and 16-bit codes.

|  | Default | Compact | Default with a target buffer of 8 entries and 2-bit tags |
| :--- | ---: | ---: | ---: |
| Instructions | 12,500,000 | 12,500,000 | 3,000,000 |
| Seeds | 300000–300624, 300700–301324 | 400000–400624, 400700–401324 | 500000–500299 |
| Custom-0 instructions | 620,016 | 616,687 | 150,476 |
| Traps | 405,871 | 410,819 | 97,408 |
| of these illegal instruction | 352,665 | 357,082 | 83,755 |
| of these misaligned atomics | 25,603 | 26,151 | 6,804 |
| `SC.W` that stored / failed | 23,063 / 19,250 | 22,630 / 19,075 | 5,451 / 4,640 |
| Clock cycles | 21,297,594 | 23,103,125 | 6,920,749 |
| **Differences** | **0** | **0** | **0** |

The small target buffer makes false predictor hits frequent. Differences that the specification allows are accepted by name and counted: `mcycle` values, `marchid`, `misa.X`, the event counters 3 to 6, `mie` reading zero, `mtvec` in direct mode, an `SC.W` that fails after another store, and the misaligned exception for atomics.

## 6. Upstream riscv-tests

`riscv-tests`, commit `d11abcf`, GCC 14.2.0. Both configurations give the same result.

| Group | Subject | Result |
| :--- | :--- | :--- |
| `rv32ui` | base instructions, `FENCE.I`, misaligned accesses | 43 / 43 |
| `rv32um` | multiply and divide | 8 / 8 |
| `rv32ua` | atomics | 10 / 10 |
| `rv32uc` | 16-bit instructions | 1 / 1 |
| `rv32mi` | machine mode | 14 / 16 |
| **Total** |  | **76 / 78** |

`rv32mi/breakpoint` tests trigger CSRs and `rv32mi/pmpaddr` tests physical memory protection; both are optional units outside this configuration.

## 7. Formal checks

`riscv-formal`, commit `c992aa6`, Yosys 0.72+120, solver boolector. The checks are bounded: no counterexample exists within the stated depth from reset, for any program and any memory contents. Multiply and divide use the alternative operations of `riscv-formal`.

| Group | Checks | Property | Depth, cycles | Default | Compact |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Consistency | 7 | `causal`: a register is read after it was written; `cover`: the harness reaches retirements; `ill`: an illegal code traps; `pc_bwd`: the PC agrees with the previous instruction; `pc_fwd`: the PC agrees with the next instruction; `reg`: a register reads the last written value; `unique`: no instruction retires twice | 10 | pass | pass |
| RV32I instructions | 37 | `add`, `addi`, `and`, `andi`, `auipc`, `beq`, `bge`, `bgeu`, `blt`, `bltu`, `bne`, `jal`, `jalr`, `lb`, `lbu`, `lh`, `lhu`, `lui`, `lw`, `or`, `ori`, `sb`, `sh`, `sll`, `slli`, `slt`, `slti`, `sltiu`, `sltu`, `sra`, `srai`, `srl`, `srli`, `sub`, `sw`, `xor`, `xori` | 10 | pass | pass |
| RV32M instructions | 8 | `div`, `divu`, `mul`, `mulh`, `mulhsu`, `mulhu`, `rem`, `remu` | 10; compact divides also 13 | pass | pass |
| 16-bit instructions | 25 | `c_add`, `c_addi`, `c_addi16sp`, `c_addi4spn`, `c_and`, `c_andi`, `c_beqz`, `c_bnez`, `c_j`, `c_jal`, `c_jalr`, `c_jr`, `c_li`, `c_lui`, `c_lw`, `c_lwsp`, `c_mv`, `c_or`, `c_slli`, `c_srai`, `c_srli`, `c_sub`, `c_sw`, `c_swsp`, `c_xor` | 10 | pass | pass |
| `liveness` | 1 | every instruction retires | 24 | pass | pass |

Total: 78 of 78 in each configuration, and 4 of 4 divide checks at depth 13 in the compact one.

Units of the compact configuration, proven for any number of cycles by k-induction:

| Unit | Property | Result |
| :--- | :--- | :--- |
| Shared atomic comparator | the result of every atomic operation equals the reference | proven |
| Dot products in DSP blocks | the four int8 products equal the reference | proven |
| Matrix accumulator in DSP blocks | the accumulator equals the reference | proven |

## 8. Special tests

**Debug halts.** The halt test runs with 200 patterns of random halt and resume times: 28,045 halts in each configuration, 0 failures.

**int8 matrix benchmark.** 32×32 int8 matrix product on the benchmark SoC, three versions of the same C file. All results are equal (hash 1186966129), in both configurations.

| Version | Cycles | Speed-up |
| :--- | ---: | ---: |
| RV32IM code | 153,934 | 1.0× |
| `PDOTA` | 21,977 | 7.0× |
| `POPA` | 15,934 | 9.7× |

**Embench-IoT 1.0.** All 19 programs in RTL simulation, default configuration, `rv32im`, `-O2 -mcmodel=medany -ffunction-sections`, GCC 14.2.0. Every program passes its own check. The score is the speed per MHz relative to the reference of Embench 1.0, a Cortex-M4 at 16 MHz.

| Program | Instructions | Cycles | IPC | Score |
| :--- | ---: | ---: | ---: | ---: |
| aha-mont64 | 4,494,473 | 4,696,707 | 0.96 | 0.85 |
| crc32 | 4,179,484 | 4,179,862 | 1.00 | 0.96 |
| cubic | 6,994,253 | 7,723,149 | 0.91 | 0.51 |
| edn | 3,500,339 | 3,756,143 | 0.93 | 1.07 |
| huffbench | 2,692,603 | 2,902,440 | 0.93 | 1.42 |
| matmult-int | 3,183,422 | 3,590,360 | 0.89 | 1.11 |
| minver | 4,727,568 | 5,397,487 | 0.88 | 0.74 |
| nbody | 3,508,343 | 3,836,136 | 0.91 | 0.73 |
| nettle-aes | 4,091,453 | 4,132,981 | 0.99 | 0.97 |
| nettle-sha256 | 4,052,756 | 4,099,336 | 0.99 | 0.97 |
| nsichneu | 2,237,997 | 3,794,003 | 0.59 | 1.05 |
| picojpeg | 3,863,313 | 3,962,033 | 0.98 | 1.02 |
| qrduino | 2,916,639 | 3,199,958 | 0.91 | 1.33 |
| sglib-combined | 2,334,094 | 2,758,952 | 0.85 | 1.44 |
| slre | 2,426,743 | 2,619,375 | 0.93 | 1.53 |
| st | 4,076,430 | 4,364,690 | 0.93 | 0.93 |
| statemate | 2,319,514 | 2,368,654 | 0.98 | 1.69 |
| ud | 3,414,223 | 3,785,231 | 0.90 | 1.06 |
| wikisort | 1,559,975 | 1,743,605 | 0.89 | 1.59 |
| **Geometric mean** |  |  | **0.91** | **1.06** |

**Divider.** 4,000,676 divides of the compact divider unit compared with C arithmetic in simulation: 0 wrong.

**Default configuration and the compact option.** The synthesised netlist of the default configuration at `3cdbb26`, which added `COMPACT`, was compared with the netlist before it (`a2159d2`): 2,807 end points, 0 different.

## 9. Check of all instruction codes

Every 32-bit code (2³⁰) and every 16-bit code (49,152) goes through the decode logic of the core. The result is compared with a table made from `riscv-opcodes`, which was itself compared with Spike.

| Codes | Result |
| :--- | :--- |
| Undefined codes that execute | 0 |
| Defined codes that trap | 0 |
| Custom-0 | `funct3` 0 to 6 execute, 7 traps |

## 10. Test bench quality

Planted bugs, one at a time in a copy of the RTL, and negative controls. A test counts only if it reports them.

| Planted bug or control | Found by |
| :--- | :--- |
| `ECALL`, `EBREAK`, `MRET`, `WFI` with register fields execute | comparison with Spike (seed 15, instruction 1,125); `undef_system` |
| 16-bit codes of Zcb execute | comparison with Spike (seed 1, instruction 417); `undef_rvc` |
| `LR.W` with `rs2` = 7 executes | check of all codes (4,096 codes) |
| `SLLI x31, rs1, 31` traps | check of all codes (32 codes and `C.SLLI x31, 31`) |
| `C.LWSP` to `x0` executes | check of all codes (32 codes) |
| `SC.W` always reports success (RTL `634e1eb`) | architecture tests |
| Wrong comparison of atomics, compact | formal proof of the unit |
| Wrong operand of a dot product, compact | formal proof of the unit |
| Missing clear of the accumulator, compact | formal proof of the unit |
| Debug register write skipped | `run_negative.sh` |
| Wrong expected matrix element | `run_negative.sh` |
| Skipped number in the expected trace order | `run_negative.sh` |

## 11. Board

Digilent Arty A7-100T, both configurations. The program is part of the bitstream; the board prints its own report on the UART. The cycle counter of the SoC gives the time.

| Configuration | Benchmark | Clock | Run | Cycles | Time | Per MHz | Score | Check |
| :--- | :--- | :---: | ---: | ---: | ---: | :---: | ---: | :--- |
| Default | CoreMark, `rv32im` | 110 MHz | 5,500 iterations | 1,472,423,714 | 13.4 s | 3.735 | 410.9 CoreMark | CRCs right |
| Default | CoreMark, `rv32imac` | 110 MHz | 5,500 iterations | 1,531,211,254 | 13.9 s | 3.592 | 395.1 CoreMark | CRCs right |
| Default | Dhrystone 2.1 | 110 MHz | 1,000,000 runs | 330,000,087 | 3.0 s | 1.725 | 189.7 DMIPS | final values right |
| Compact | CoreMark, `rv32im` | 110 MHz | 5,500 iterations | 1,472,423,714 | 13.4 s | 3.735 | 410.9 CoreMark | CRCs right |
| Compact | CoreMark, `rv32imac` | 110 MHz | 5,500 iterations | 1,531,211,254 | 13.9 s | 3.592 | 395.1 CoreMark | CRCs right |
| Compact | Dhrystone 2.1 | 110 MHz | 1,000,000 runs | 333,000,087 | 3.0 s | 1.709 | 188.0 DMIPS | final values right |

CoreMark prints "Correct operation validated" after comparing the CRCs of its list, matrix and state parts (`0xe714`, `0x1fd7`, `0x8e3a`). Dhrystone compares its final variables. The CoreMark sources are the unmodified EEMBC files, checked by MD5.

Compiler: GCC 14.2.0, `-mabi=ilp32`.

- CoreMark: `-O3 -funroll-all-loops -finline-limit=10000 --param max-inline-insns-auto=200 -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`
- Dhrystone: `-O3 -fno-inline -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`, `rv32im`

The same programs in simulation, 40 iterations and 20,000 runs: 3.734 CoreMark/MHz and 1.724 DMIPS/MHz (default), 3.734 and 1.709 (compact).

## 12. FPGA implementation

AMD Vivado 2023.2, `xc7a100tcsg324-1`, full build of the benchmark design at RTL commit `65ca4b4`. All timing constraints are met.

| Configuration | Part | LUTs | of these logic | of these memory | Registers | DSP blocks | Block RAM (36 Kb) | Clock | Slack, setup / hold |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| Default | core | 6,396 | 6,136 | 260 | 2,568 | 6 | 0 | 110 MHz | +0.356 / +0.048 ns |
| Default | core and benchmark SoC | 6,453 | 6,193 | 260 | 2,703 | 6 | 24 |  |  |
| Compact | core | 3,587 | 3,406 | 181 | 1,542 | 26 | 0 | 110 MHz | +0.353 / +0.036 ns |
| Compact | core and benchmark SoC | 3,644 | 3,463 | 181 | 1,677 | 26 | 24 |  |  |

## 13. Tool versions

| Round | Verilator | GCC | Scope | Result |
| :--- | :--- | :--- | :--- | :--- |
| Main | 5.036 | 14.2.0 (architecture tests: 15.2.0) | all other tests of this report | as listed |
| Versions of the GitHub workflow | 5.020 | 13.2 | repository regression, default configuration, commit `a69cfb8` | 6 / 6 scripts |

## 14. Errors found and fixed

| Error | Found or shown by | Fixed in |
| :--- | :--- | :--- |
| Undefined 16-bit codes executed as `NOP` | `riscv-tests` (`rv32mi/illegal`) | `b6e6ceb` |
| Shift amounts above 31 accepted | `riscv-tests` (`rv32mi/shamt`) | `b6e6ceb` |
| Undefined function fields of register instructions executed | own decoder test | `b6e6ceb` |
| `C.LUI` to `x0`, a hint, trapped | architecture tests (version 2.7.4) | `45c1421` |
| `mepc` bit 0, writes to `minstret`, undefined CSRs and codes, instructions lost at a halt | random programs; directed tests added | `24c4a82` |
| Misaligned atomics used the aligned address | `amo_misaligned` | `7f83b54` |
| Reserved bits of `mstatus` and `mie` kept their value | `csr_warl` | `7f83b54` |
| `mie` was writable | architecture tests (143 of 145) | `ea5b8c7` |
| `ECALL`, `EBREAK`, `MRET`, `WFI` with register fields executed: 4,092 codes | comparison with Spike, check of all codes | `65ca4b4` |
| Eight of the eleven 16-bit codes of Zcb executed: 976 codes | comparison with Spike, check of all codes | `65ca4b4` |

## 15. Reproducing the results

```bash
./run_tests.sh                                  # repository regression
tests/compact.sh                                # the same on the compact configuration
verif/spike/build.sh $S $B $W/spike . ""        # comparison with Spike: build
$W/spike/sim 300000 625 10000                   # first seed, seeds, instructions for each seed
fpga/arty_bench/bench.sh -f 110                 # CoreMark: build, program, run (Vivado, board)
fpga/arty_bench/bench.sh -f 110 -c              # the same for the compact configuration
fpga/arty_bench/bench.sh -b dhrystone -f 110    # Dhrystone
```

Architecture tests: [verif/README.md](verif/README.md). `riscv-tests` and `riscv-formal` come from their own repositories at the commits named above; the `riscv-formal` harness is in the 5-SIPP-ESR repository, `verif/formal`. `$S`, `$B` and `$W` are the Spike source, the Spike build and a work directory.

The matrix benchmark: `fpga/arty_bench/sw/build.sh accel -o accel.mem`, then `fpga/arty_bench/sim.sh accel.mem`. The `rv32imac` score: [fpga/arty_bench/README.md](fpga/arty_bench/README.md).
